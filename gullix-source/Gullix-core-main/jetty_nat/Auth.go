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
	"core/auth"
	"core/devicename"
	"core/jetty_grpc"
	"core/logger"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/quic-go/quic-go"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	authChallengeSize = 32
	authExporterSize  = 32
	authPublicKeySize = 32
	authPayloadSize   = authChallengeSize + authExporterSize + authPublicKeySize
)

func (info *Info) authExporter() ([]byte, error) {
	if info == nil || info.quic.Conn == nil {
		return nil, errors.New("QUIC 连接不可用")
	}
	connectionState := info.quic.Conn.ConnectionState()
	exporter, err := connectionState.TLS.ExportKeyingMaterial("gullix-auth-v1", nil, authExporterSize)
	if err != nil {
		return nil, fmt.Errorf("导出身份验证密钥失败: %w", err)
	}
	return exporter, nil
}

func authChallengePayload(challenge, exporter []byte, initiatorKey string) ([]byte, error) {
	if len(challenge) != authChallengeSize || len(exporter) != authExporterSize {
		return nil, errors.New("身份验证挑战长度无效")
	}
	initiatorPubKey, err := hex.DecodeString(initiatorKey)
	if err != nil || len(initiatorPubKey) != authPublicKeySize {
		return nil, errors.New("发起方公钥格式无效")
	}
	payload := make([]byte, 0, authPayloadSize)
	payload = append(payload, challenge...)
	payload = append(payload, exporter...)
	payload = append(payload, initiatorPubKey...)
	return payload, nil
}

func authChallengeDigest(payload []byte, responderKey string) ([]byte, error) {
	if len(payload) != authPayloadSize {
		return nil, errors.New("身份验证挑战长度无效")
	}
	responderPubKey, err := hex.DecodeString(responderKey)
	if err != nil || len(responderPubKey) != authPublicKeySize {
		return nil, errors.New("响应方公钥格式无效")
	}
	h := sha256.New()
	_, _ = h.Write([]byte("gullix-peer-auth-v1\x00"))
	_, _ = h.Write(payload)
	_, _ = h.Write(responderPubKey)
	return h.Sum(nil), nil
}

// verifyRemoteIdentity verifies proof of possession before consulting peer policy.
func (info *Info) verifyRemoteIdentity(cfg *AppConfig, expected string, locallyRequested bool) error {
	remoteKey := info.GetPubKey()
	if expected != "" && expected != remoteKey {
		return errors.New("发现结果的设备公钥不匹配")
	}
	if remoteKey == cfg.Key.PublicKey {
		return errors.New("不能连接自己")
	}
	if cfg.PeerBlocked(remoteKey) {
		return fmt.Errorf("%w: 对方公钥已被屏蔽", ErrPeerDenied)
	}
	if err := info.challengePeer(remoteKey); err != nil {
		return err
	}
	if !cfg.Common.WhiteListMode || cfg.federationPeer(remoteKey) || cfg.IsKeyAllowed(remoteKey) {
		return nil
	}
	cfg.refreshAccountPeerList(info.ctx, remoteKey)
	if cfg.PeerBlocked(remoteKey) {
		return fmt.Errorf("%w: 对方公钥已被屏蔽", ErrPeerDenied)
	}
	if cfg.IsKeyAllowed(remoteKey) {
		return nil
	}

	approver := GetConnApprover()
	if approver == nil || cfg.Lighthouse.Serve {
		return fmt.Errorf("%w: 未授权的公钥代号 %s", ErrPeerDenied, remoteKey)
	}
	ctx, cancel := context.WithTimeout(info.ctx, ApproveTimeout)
	defer cancel()
	label := info.GetName()
	if !devicename.Valid(label) || strings.HasPrefix(label, "@lighthouse:") {
		label = remoteKey
	}
	result, err := approver.Approve(ctx, ApproveRequest{
		PubKey: remoteKey, Name: label, Addr: info.Addr.String(),
	})
	if err != nil {
		return fmt.Errorf("%w: 接入审批未完成: %w", ErrPeerDenied, err)
	}
	if !result.Allow {
		return fmt.Errorf("%w: 对方拒绝了接入请求", ErrPeerDenied)
	}
	if result.Write {
		if err := cfg.TrustPeer(remoteKey, label, false); err != nil {
			logger.Sugar.Warnf("持久化白名单失败: %v", err)
			return fmt.Errorf("%w: 无法保存信任: %w", ErrPeerDenied, err)
		}
	}
	return nil
}

func (info *Info) challengePeer(remoteKey string) error {
	ctx, cancel := context.WithTimeout(info.ctx, 5*time.Second)
	defer cancel()
	var challenge [32]byte
	if _, err := rand.Read(challenge[:]); err != nil {
		return fmt.Errorf("生成挑战码失败: %w", err)
	}
	exporter, err := info.authExporter()
	if err != nil {
		return err
	}
	cfg := NatInfoMgr.GetConfig()
	payload, err := authChallengePayload(challenge[:], exporter, cfg.Key.PublicKey)
	if err != nil {
		return err
	}
	digest, err := authChallengeDigest(payload, remoteKey)
	if err != nil {
		return err
	}
	proof, err := info.grpcClient.AuthChallenge(ctx, &jetty_grpc.AuthChallengeRequest{
		Code: hex.EncodeToString(payload),
	})
	if err != nil {
		if peerDenied(err) || peerDenied(context.Cause(info.quic.Conn.Context())) {
			return fmt.Errorf("%w: 对方拒绝了接入请求", ErrPeerDenied)
		}
		return fmt.Errorf("身份验证请求失败: %w", err)
	}
	if !proof.GetSuccess() || !auth.VerifySignature(remoteKey, digest, proof.GetRemoteSig()) {
		return errors.New("签名核对失败！检测到身份伪造")
	}
	return nil
}

// Application errors inside the peer's gRPC transport arrive as status text.
// Keep the rejection distinct from unreachable paths, which may use a relay.
func peerDenied(err error) bool {
	var app *quic.ApplicationError
	return errors.Is(err, ErrPeerDenied) || status.Code(err) == codes.PermissionDenied ||
		errors.As(err, &app) && app.ErrorCode == 403 ||
		err != nil && strings.Contains(err.Error(), "Application error 0x193 (remote)")
}

func (info *Info) awaitRemoteApproval() error {
	ctx, cancel := context.WithTimeout(info.ctx, ApproveTimeout+10*time.Second)
	defer cancel()
	result, err := info.grpcClient.AwaitPeerApproval(ctx, &jetty_grpc.Null{})
	if status.Code(err) == codes.Unimplemented { // Earlier peers and lighthouses.
		return nil
	}
	if peerDenied(err) || peerDenied(context.Cause(info.quic.Conn.Context())) {
		return fmt.Errorf("%w: 对方拒绝了接入请求", ErrPeerDenied)
	}
	if err != nil {
		return fmt.Errorf("等待对方确认接入失败: %w", err)
	}
	if !result.GetSuccess() {
		return ErrPeerDenied
	}
	return nil
}

func (a *AppConfig) IsKeyAllowed(key string) bool {
	a.mu.RLock()
	defer a.mu.RUnlock()
	return a.isKeyAllowedLocked(key)
}

func (a *AppConfig) isKeyAllowedLocked(key string) bool {
	_, ok := a.Whitelist[key]
	return ok || a.isAccountPeerLocked(key)
}

func (a *AppConfig) isAccountPeerLocked(key string) bool {
	_, accountPeer := a.accountPeers[key]
	return accountPeer && time.Now().Before(a.accountPeersUntil)
}

// HandleAuthChallenge 接收主机的挑战码，使用本地私钥签名，并打包成 "公钥|签名" 的格式返回
func HandleAuthChallenge(info *Info, challengeHex string) Msg {
	payload, err := hex.DecodeString(challengeHex)
	if err != nil || len(payload) != authPayloadSize {
		return Msg{Success: false, Message: "非法的挑战码格式"}
	}

	cfg := NatInfoMgr.GetConfig()
	myPrivateKey := cfg.Key.PrivateKey
	myPublicKey := cfg.Key.PublicKey
	exporter, err := info.authExporter()
	if err != nil || subtle.ConstantTimeCompare(payload[authChallengeSize:authChallengeSize+authExporterSize], exporter) != 1 {
		return Msg{Success: false, Message: "挑战码与当前连接不匹配"}
	}
	digest, err := authChallengeDigest(payload, myPublicKey)
	if err != nil {
		return Msg{Success: false, Message: "非法的挑战码格式"}
	}

	signature, err := auth.SignChallenge(myPrivateKey, digest)
	if err != nil {
		return Msg{Success: false, Message: "内部签名计算失败"}
	}

	replyMessage := fmt.Sprintf("%s|%s", myPublicKey, signature)

	return Msg{
		Success: true,
		Message: replyMessage,
	}
}
