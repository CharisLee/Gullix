/*
   Copyright (C) 2026  X140J

   This program is free software: you can redistribute it and/or modify
   it under the terms of the GNU Affero General Public License as published by
   the Free Software Foundation, either version 3 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU Affero General Public License for more details.

   You should have received a copy of the GNU Affero General Public License
   along with this program.  If not, see <https://www.gnu.org/licenses/>.
*/

package JettyNat

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/netip"
	"sort"
	"strings"
	"sync"
	"time"

	"core/core_grpc"
	"core/logger"

	"github.com/quic-go/quic-go"
)

const (
	ForwardTYPE    = "Forward"
	ForwardMsg     = "ForwardMsg"
	ForwardStopMsg = "ForwardStopMsg"
	UDPIdleTimeout = 2 * time.Minute
)

type Forward struct {
	Target    *Info
	Name      string
	Master    bool
	Info      ForwardInfo // 假设这是你原来的类型
	requested bool
	cancel    context.CancelFunc
	ctx       context.Context

	ln          net.Listener // TCP 监听器
	udpLn       *net.UDPConn // UDP 监听器
	udpSessions sync.Map     // 映射: string(ClientAddr) -> quic.Stream (用于 UDP 会话复用)
}

func (info *Info) StartForward(data *Forward) error {
	parent := info.ctx
	if parent == nil {
		parent = context.Background()
	}
	ctx, cancel := context.WithCancel(parent)

	f := &Forward{
		Target:    info,
		Name:      data.Name,
		Master:    data.Master,
		Info:      data.Info,
		requested: data.requested,
		cancel:    cancel,
		ctx:       ctx,
	}

	// Bind before publishing the forward, so an occupied port cannot become a
	// ghost service in the UI or emit a successful start event.
	if data.Master {
		switch data.Info.Proto {
		case "tcp":
			ln, err := net.Listen("tcp", data.Info.RAddr)
			if err != nil {
				cancel()
				return err
			}
			f.ln = ln
		case "udp":
			addr, err := net.ResolveUDPAddr("udp", data.Info.RAddr)
			if err != nil {
				cancel()
				return err
			}
			ln, err := net.ListenUDP("udp", addr)
			if err != nil {
				cancel()
				return err
			}
			f.udpLn = ln
		default:
			cancel()
			return errors.New("unsupported forwarding protocol")
		}
	}
	info.mu.Lock()
	if info.Forwards == nil {
		info.Forwards = make(map[string]*Forward)
	}
	if _, exists := info.Forwards[data.Name]; exists {
		info.mu.Unlock()
		if f.ln != nil {
			f.ln.Close()
		}
		if f.udpLn != nil {
			f.udpLn.Close()
		}
		cancel()
		return errors.New("forward already exists")
	}
	info.Forwards[data.Name] = f
	info.mu.Unlock()
	go func() {
		<-ctx.Done()
		info.mu.Lock()
		delete(info.Forwards, data.Name)
		info.mu.Unlock()
		SendNewDisForwardCh(f)
		if info.GetStatus() != "Offline" {
			_ = info.ControlStreamSendMsg(Msg{Type: ForwardStopMsg, Message: data.Name})
		}
	}()
	logger.Sugar.Infof("start forward [%s]: %s -> %s", data.Info.Proto, data.Info.LAddr, data.Info.RAddr)
	go SendNewForwardCh(f)
	if data.Master {
		if data.Info.Proto == "tcp" {
			go f.RunMaster(info)
		} else {
			go f.RunUDPMaster(info)
		}
	}

	return nil
}

func (info *Info) GetOnForwardServer() []*core_grpc.ForwardDTO {
	// 复制后再转换：v.ToDTO() 会读取 Target 的字段，不宜长时间持有 info.mu
	forwards := info.snapshotForwards()

	list := make([]*core_grpc.ForwardDTO, 0, len(forwards))
	for _, v := range forwards {
		list = append(list, v.ToDTO())
	}

	sort.Slice(list, func(i, j int) bool {
		return list[i].Name < list[j].Name
	})

	return list
}

func (f *Forward) RunCustomer(stream *quic.Stream) {
	logger.Sugar.Infof("RunCustomer stream id: %d", stream.StreamID())
	if !f.canDialTarget() {
		stream.CancelRead(403)
		stream.CancelWrite(403)
		return
	}

	if f.Info.Proto == "tcp" {
		rc, err := (&net.Dialer{}).DialContext(f.ctx, "tcp", f.Info.LAddr)
		if err != nil {
			logger.Sugar.Errorf("RunCustomer TCP dial error: %s", err)
			stream.Close()
			return
		}
		go f.pipe(stream, rc)

	} else if f.Info.Proto == "udp" {
		f.runUDPCustomer(stream)
	}
}

func (f *Forward) RunMaster(info *Info) {
	logger.Sugar.Infof("RunMaster TCP listen: %s", f.Info.RAddr)

	for {
		conn, err := f.ln.Accept()
		if err != nil {
			select {
			case <-f.ctx.Done():
				return
			default:
				logger.Sugar.Errorf("Accept error: %s", err)
				continue
			}
		}

		go func() {
			stream, id, err := info.OpenDataStream()
			if err != nil {
				conn.Close()
				return
			}

			req, err := info.ControlStreamRequest(Msg{Type: ForwardMsg, Message: f.Name, StreamID: id})
			if err != nil || !req.Success {
				conn.Close()
				stream.Close()
				f.Stop()
				return
			}

			go f.pipe(stream, conn)
		}()
	}
}

func (f *Forward) RunUDPMaster(info *Info) {
	logger.Sugar.Infof("RunMaster UDP listen: %s", f.Info.RAddr)
	buf := make([]byte, 65535)

	for {
		n, clientAddr, err := f.udpLn.ReadFromUDP(buf)
		if err != nil {
			select {
			case <-f.ctx.Done():
				return
			default:
				logger.Sugar.Error("UDP Read error:", err)
				continue
			}
		}

		payload := make([]byte, n)
		copy(payload, buf[:n])

		val, ok := f.udpSessions.Load(clientAddr.String())
		var stream *quic.Stream

		if !ok {
			s, id, err := info.OpenDataStream()
			if err != nil {
				continue
			}
			req, err := info.ControlStreamRequest(Msg{Type: ForwardMsg, Message: f.Name, StreamID: id})
			if err != nil || !req.Success {
				s.Close()
				continue
			}

			stream = s
			f.udpSessions.Store(clientAddr.String(), stream)

			go func(addr *net.UDPAddr, st *quic.Stream) {
				defer f.udpSessions.Delete(addr.String())
				defer st.Close()

				for {
					st.SetReadDeadline(time.Now().Add(UDPIdleTimeout))
					data, err := readUdpFrame(st)
					if err != nil {
						return // Stream 关闭或超时
					}
					f.udpLn.WriteToUDP(data, addr)
				}
			}(clientAddr, stream)

		} else {
			stream = val.(*quic.Stream)
		}

		stream.SetWriteDeadline(time.Now().Add(UDPIdleTimeout))
		writeUdpFrame(stream, payload)
	}
}

func (f *Forward) runUDPCustomer(stream *quic.Stream) {
	addr, err := net.ResolveUDPAddr("udp", f.Info.LAddr)
	if err != nil {
		stream.Close()
		return
	}

	if !f.canDialTarget() {
		stream.CancelRead(403)
		stream.CancelWrite(403)
		return
	}
	conn, err := (&net.Dialer{}).DialContext(f.ctx, "udp", addr.String())
	if err != nil {
		stream.Close()
		return
	}

	go func() {
		defer stream.Close()
		buf := make([]byte, 65535)
		for {
			conn.SetReadDeadline(time.Now().Add(UDPIdleTimeout))
			n, err := conn.Read(buf)
			if err != nil {
				return
			}
			stream.SetWriteDeadline(time.Now().Add(UDPIdleTimeout))
			writeUdpFrame(stream, buf[:n])
		}
	}()

	defer conn.Close()
	for {
		stream.SetReadDeadline(time.Now().Add(UDPIdleTimeout))
		data, err := readUdpFrame(stream)
		if err != nil {
			return
		}
		conn.Write(data)
	}
}

func (f *Forward) pipe(a io.ReadWriteCloser, b io.ReadWriteCloser) {
	done := make(chan struct{}, 2)

	go func() {
		io.Copy(a, b)
		done <- struct{}{}
	}()
	go func() {
		io.Copy(b, a)
		done <- struct{}{}
	}()

	select {
	case <-done:
	case <-f.ctx.Done():
	}

	var once sync.Once
	once.Do(func() {
		a.Close()
		b.Close()
	})
}

func (f *Forward) Stop() {
	if f.cancel != nil {
		f.cancel()
	}
	if f.ln != nil {
		f.ln.Close()
	}
	if f.udpLn != nil {
		f.udpLn.Close()
	}
}

func writeUdpFrame(w io.Writer, data []byte) error {
	length := uint16(len(data))
	if err := binary.Write(w, binary.BigEndian, length); err != nil {
		return err
	}
	_, err := w.Write(data)
	return err
}

func readUdpFrame(r io.Reader) ([]byte, error) {
	var length uint16
	if err := binary.Read(r, binary.BigEndian, &length); err != nil {
		return nil, err
	}
	buf := make([]byte, length)
	_, err := io.ReadFull(r, buf)
	return buf, err
}

func JettyForwardHandler(info *Info, msg Msg) error {
	if info == nil {
		return errors.New("内部错误：连接对象为空")
	}

	var forwardMsg *Forward
	if err := json.Unmarshal(msg.Data, &forwardMsg); err != nil {
		return fmt.Errorf("解析转发参数失败: %w", err)
	}
	if forwardMsg == nil {
		return errors.New("转发参数为空")
	}
	// 对端可以构造任意载荷，必须在这里拦住非法参数，否则后面会空指针/起非法监听
	if forwardMsg.Info.Proto != "tcp" && forwardMsg.Info.Proto != "udp" {
		return fmt.Errorf("非法的转发协议: %q", forwardMsg.Info.Proto)
	}
	if !IsValidIPPort(forwardMsg.Info.LAddr) {
		return fmt.Errorf("非法的本地监听地址: %q", forwardMsg.Info.LAddr)
	}
	listenAddr, err := netip.ParseAddrPort(forwardMsg.Info.RAddr)
	if err != nil || listenAddr.Port() == 0 {
		return fmt.Errorf("非法的监听地址或端口: %q", forwardMsg.Info.RAddr)
	}
	if forwardMsg.Name == "" {
		return errors.New("转发名称为空")
	}

	err = info.StartRemoteForward(forwardMsg)
	if err != nil {
		log.Println(err)
		return err
	}

	return err
}

func JettForwardByNameHandler(info *Info, msg Msg) error {
	var RAddr string
	_ = json.Unmarshal(msg.Data, &RAddr)

	err := info.startForwardByName(msg.Message, RAddr)
	if err != nil {
		return err
	}
	return nil
}

func JettForwardByLAddrProtoHandler(info *Info, msg Msg) error {
	if info == nil {
		return errors.New("内部错误：连接对象为空")
	}

	var RAddr string
	if err := json.Unmarshal(msg.Data, &RAddr); err != nil {
		return fmt.Errorf("解析远端地址失败: %w", err)
	}
	if RAddr == "" {
		return errors.New("远端地址为空")
	}

	// message 形如 "节点名|监听地址|协议"，必须是 3 段，否则 args[1]/args[2] 会下标越界
	args := strings.Split(msg.Message, "|")
	if len(args) != 3 || args[1] == "" || args[2] == "" {
		return fmt.Errorf("非法的转发标识: %q", msg.Message)
	}

	err := info.startForwardByAddrProto(args[1], args[2], RAddr)
	if err != nil {
		return err
	}
	return nil
}
