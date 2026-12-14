package integration

import (
	"bytes"
	"context"
	pb "core/core_grpc"
	"core/desktopinit"
	JettyNat "core/jetty_nat"
	"core/tun"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
	"gopkg.in/ini.v1"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type node struct {
	directory string // test-only fixture observation
	api       pb.CoreEngineClient
	ctx       context.Context
	pub, udp  string
	done      chan struct{}
	waitErr   error
	conn      *grpc.ClientConn
}

func freeTCP(t *testing.T) string {
	l, e := net.Listen("tcp", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	a := l.Addr().String()
	l.Close()
	return a
}
func startNode(t *testing.T, binary, name string, customize ...func(*ini.File)) *node {
	t.Helper()
	return startNodeWithToken(t, binary, name, "", customize...)
}

func startNodeWithToken(t *testing.T, binary, name, token string, customize ...func(*ini.File)) *node {
	t.Helper()
	dir := t.TempDir()
	r, e := desktopinit.Create(dir, name)
	if e != nil {
		t.Fatal(e)
	}
	if token != "" {
		credential, err := json.Marshal(map[string]string{"publicKey": r.PublicKey, "token": token})
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, "config", "account.json"), credential, 0600); err != nil {
			t.Fatal(err)
		}
	}
	u, e := net.ListenPacket("udp", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	udp := u.LocalAddr().String()
	_, port, _ := net.SplitHostPort(udp)
	u.Close()
	endpoint := freeTCP(t)
	config, e := ini.Load(filepath.Join(dir, "config/core.ini"))
	if e != nil {
		t.Fatal(e)
	}
	config.Section("CommonConfig").Key("CoreGRPCAddr").SetValue(endpoint)
	config.Section("CommonConfig").Key("listenPort").SetValue(port)
	for _, apply := range customize {
		apply(config)
	}
	if e = config.SaveTo(filepath.Join(dir, "config/core.ini")); e != nil {
		t.Fatal(e)
	}
	cmd := exec.Command(binary, "--data-dir", dir, "--no-pause")
	var diagnostics, output bytes.Buffer
	cmd.Stderr = &diagnostics
	cmd.Stdout = &output
	if e = cmd.Start(); e != nil {
		t.Fatal(e)
	}
	n := &node{directory: dir, pub: r.PublicKey, udp: udp, done: make(chan struct{})}
	go func() {
		n.waitErr = cmd.Wait()
		close(n.done)
	}()
	t.Cleanup(func() {
		if n.conn != nil {
			n.conn.Close()
		}
		cmd.Process.Kill()
		<-n.done
		if t.Failed() {
			t.Logf("%s stderr: %s", name, diagnostics.String())
			for _, line := range strings.Split(output.String(), "\n") {
				if strings.Contains(line, "Control stream") || strings.Contains(line, "反向") || strings.Contains(line, "Accept Info") || strings.Contains(line, "StartControlStream") {
					t.Logf("%s handshake: %s", name, line)
				}
			}
		}
	})
	pass := config.Section("KeyConfig").Key("PassKey").String()
	n.ctx = metadata.AppendToOutgoingContext(context.Background(), "x-gullix-key", pass)
	deadline := time.Now().Add(12 * time.Second)
	for time.Now().Before(deadline) {
		select {
		case <-n.done:
			t.Fatalf("%s exited before becoming ready: %v", name, n.waitErr)
		default:
		}
		pem, err := os.ReadFile(filepath.Join(dir, "config/control-cert.pem"))
		if err == nil {
			roots := x509.NewCertPool()
			roots.AppendCertsFromPEM(pem)
			conn, err := grpc.NewClient(endpoint, grpc.WithTransportCredentials(credentials.NewTLS(&tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS12})))
			if err == nil {
				api := pb.NewCoreEngineClient(conn)
				ctx, cancel := context.WithTimeout(n.ctx, 200*time.Millisecond)
				_, err = api.GetViewInfo(ctx, &pb.NullRequest{})
				cancel()
				if err == nil {
					n.conn = conn
					n.api = api
					return n
				}
				conn.Close()
			}
		}
		time.Sleep(150 * time.Millisecond)
	}
	t.Fatal("core did not become ready")
	return nil
}
func must(t *testing.T, r *pb.BaseResponse, e error) {
	t.Helper()
	if e != nil {
		t.Fatal(e)
	}
	if r == nil || !r.Success {
		t.Fatalf("operation rejected: %v", r)
	}
}

func grantForwardPermission(t *testing.T, local, peer *node, capability, address, protocol string) {
	t.Helper()
	endpoint, err := netip.ParseAddrPort(address)
	if err != nil {
		t.Fatal(err)
	}
	r, err := local.api.SetPeerPermission(local.ctx, &pb.SetPeerPermissionRequest{
		PublicKey: peer.pub, Capability: capability, Network: endpoint.Addr().String(), Protocol: protocol,
		PortStart: uint32(endpoint.Port()), PortEnd: uint32(endpoint.Port()),
	})
	must(t, r, err)
}

func grantForwarding(t *testing.T, consumer, publisher *node, listenAddr, serviceAddr, protocol string) {
	t.Helper()
	grantForwardPermission(t, consumer, publisher, JettyNat.CapabilityForwardListen, listenAddr, protocol)
	grantForwardPermission(t, publisher, consumer, JettyNat.CapabilityForwardDial, serviceAddr, protocol)
}

func TestSameAccountPublishedForwardRoundTrip(t *testing.T) {
	binary := os.Getenv("GULLIX_TEST_BINARY")
	if binary == "" {
		t.Skip("set GULLIX_TEST_BINARY to run real two-process integration")
	}
	var roster sync.Map
	portal := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var request struct {
			PublicKey string `json:"publicKey"`
		}
		if err := json.NewDecoder(r.Body).Decode(&request); err != nil {
			http.Error(w, "invalid request", http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/api/device/challenge":
			_ = json.NewEncoder(w).Encode(map[string]string{"challengeId": "test", "challenge": "test"})
		case "/api/device/account-peers":
			roster.Store(request.PublicKey, "Account peer")
			peers := map[string]string{}
			roster.Range(func(key, name any) bool {
				if key != request.PublicKey {
					peers[key.(string)] = name.(string)
				}
				return true
			})
			_ = json.NewEncoder(w).Encode(peers)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(portal.Close)
	t.Setenv("GULLIX_PORTAL_URL", portal.URL)
	a := startNodeWithToken(t, binary, "Consumer", strings.Repeat("a", 64))
	b := startNodeWithToken(t, binary, "Publisher", strings.Repeat("b", 64))
	r, err := a.api.DirectConnect(a.ctx, &pb.DirectConnectRequest{Addr: b.udp})
	must(t, r, err)
	grants, err := a.api.GetPeerPermissions(a.ctx, &pb.GetPeerPermissionsRequest{PublicKey: b.pub})
	if err != nil || len(grants.GetGrants()) != 2 {
		t.Fatalf("same-account permission defaults: %v, %v", grants, err)
	}

	echo, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	go func() {
		conn, err := echo.Accept()
		if err == nil {
			defer conn.Close()
			_, _ = io.Copy(conn, conn)
		}
	}()
	ip, port, _ := net.SplitHostPort(echo.Addr().String())
	r, err = b.api.SetNewForward(b.ctx, &pb.SetNewForwardRequest{IP: ip, Proto: "tcp", Ports: []string{port}})
	must(t, r, err)
	services, err := a.api.GetInfoForwards(a.ctx, &pb.GetInfoByNameRequest{Name: b.pub})
	if err != nil || len(services.GetList()) != 1 {
		t.Fatalf("remote discovery: %v, %v", services, err)
	}
	listen := freeTCP(t)
	r, err = a.api.OpenForward(a.ctx, &pb.OpenForwardRequest{TargetName: b.pub, ForwardName: services.List[0].Name, ListenAddr: listen})
	must(t, r, err)
	conn, err := net.DialTimeout("tcp", listen, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(3 * time.Second))
	if _, err := io.WriteString(conn, "test"); err != nil {
		t.Fatal(err)
	}
	var reply [4]byte
	if _, err := io.ReadFull(conn, reply[:]); err != nil || string(reply[:]) != "test" {
		t.Fatalf("same-account forward round trip: %q, %v", reply, err)
	}
}

func TestDesktopTLSAuthAndTCPRoundTrip(t *testing.T) {
	binary := os.Getenv("GULLIX_TEST_BINARY")
	if binary == "" {
		t.Skip("set GULLIX_TEST_BINARY to run real two-process integration")
	}
	a := startNode(t, binary, "Windows电脑#panda")
	b := startNode(t, binary, "Windows电脑#koala")
	// Real TLS channels trust only the certificate exported by each process.
	unauthenticated, stop := context.WithTimeout(context.Background(), 4*time.Second)
	defer stop()
	if _, e := a.api.GetVersion(unauthenticated, &pb.NullRequest{}); status.Code(e) != codes.Unauthenticated {
		t.Fatalf("GetVersion without PassKey: %v", e)
	}
	stream, e := a.api.SubscribeCurrentSpeed(context.Background(), &pb.SubscribeConnectRequest{})
	if e == nil {
		_, e = stream.Recv()
	}
	if status.Code(e) != codes.Unauthenticated {
		t.Fatalf("unauthorized stream accepted: %v", e)
	}
	ctx, cancel := context.WithTimeout(a.ctx, 4*time.Second)
	defer cancel()
	build, e := a.api.GetVersion(ctx, &pb.NullRequest{})
	if e != nil {
		t.Fatalf("GetVersion with PassKey: %v", e)
	}
	versionCommand := exec.CommandContext(ctx, binary, "--version")
	versionCommand.Dir = t.TempDir()
	line, e := versionCommand.Output()
	if e != nil || build.GetVersion() == "" || build.GetPlatform() == "" ||
		!strings.HasPrefix(string(line), "Gullix-core "+build.GetVersion()+" ") ||
		(build.GetCommit() != "" && !strings.Contains(string(line), "commit "+build.GetCommit())) {
		t.Fatalf("GetVersion and CLI differ: RPC=%v CLI=%q error=%v", build, line, e)
	}
	speed, e := a.api.SubscribeCurrentSpeed(ctx, &pb.SubscribeConnectRequest{})
	if e != nil {
		t.Fatal(e)
	}
	if _, e = speed.Recv(); e != nil {
		t.Fatal(e)
	}
	// No peers yet: this exercises persisted consent and RPC boundaries without
	// creating a TUN interface, changing routes, or touching the hosts file.
	settings, err := a.api.GetCoreConfig(a.ctx, &pb.GetCoreConfigRequest{})
	if err != nil {
		t.Fatal(err)
	}
	settings.Data.TunOn = true
	_, err = a.api.UpdateConfig(a.ctx, &pb.UpdateConfigRequest{Data: settings.Data})
	if tun.IsAdmin() {
		if err != nil {
			t.Fatal(err)
		}
	} else if status.Code(err) != codes.FailedPrecondition {
		t.Fatalf("missing elevation gate: %v", err)
	}
	settings, err = a.api.GetCoreConfig(a.ctx, &pb.GetCoreConfigRequest{})
	if err != nil {
		t.Fatal(err)
	}
	if settings.Data.TunOn != tun.IsAdmin() {
		t.Fatal("TUN consent not reflected")
	}
	settings.Data.TunOn = false
	settings.Data.Name = "新名称"
	updated, err := a.api.UpdateConfig(a.ctx, &pb.UpdateConfigRequest{Data: settings.Data})
	must(t, updated, err)
	settings, err = a.api.GetCoreConfig(a.ctx, &pb.GetCoreConfigRequest{})
	if err != nil || settings.Data.TunOn {
		t.Fatal("TUN disable failed", err)
	}
	t.Log("TUN settings RPC and privilege gate passed without network configuration changes")
	r, e := a.api.TrustPeer(a.ctx, &pb.TrustPeerRequest{PublicKey: b.pub, Label: "B"})
	must(t, r, e)
	_, denied := a.api.DirectConnect(a.ctx, &pb.DirectConnectRequest{Addr: b.udp})
	if denied == nil {
		t.Fatal("one-sided trust accepted caller A at B")
	}
	// Without a receiving approval client, one-sided trust still fails closed.
	if status.Code(denied) != codes.PermissionDenied {
		t.Fatalf("unexpected one-sided trust error: %v", denied)
	}
	connections, err := b.api.GetAllConnections(b.ctx, &pb.GetAllConnectionsRequest{})
	if err != nil {
		t.Fatal(err)
	}
	for _, peer := range connections.GetList() {
		if peer.GetPublicKey() == a.pub && peer.GetStatus() == "Online" {
			t.Fatal("untrusted caller registered as online")
		}
	}
	t.Log("one-sided trust rejected and did not register the caller")
	r, e = b.api.TrustPeer(b.ctx, &pb.TrustPeerRequest{PublicKey: a.pub, Label: "A"})
	must(t, r, e)
	r, e = a.api.DirectConnect(a.ctx, &pb.DirectConnectRequest{Addr: b.udp})
	must(t, r, e)
	var peer *pb.InfoDTO
	for i := 0; i < 50; i++ {
		list, e := a.api.GetAllConnections(a.ctx, &pb.GetAllConnectionsRequest{})
		if e != nil {
			t.Fatal(e)
		}
		for _, d := range list.List {
			if d.PublicKey == b.pub {
				peer = d
			}
		}
		if peer != nil && peer.Status == "Online" {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if peer == nil || peer.PublicKey != b.pub || peer.Status != "Online" {
		t.Fatalf("peer identity/state missing: %v", peer)
	}
	echo, e := net.Listen("tcp", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	defer echo.Close()
	go func() {
		for {
			c, e := echo.Accept()
			if e != nil {
				return
			}
			go func() { defer c.Close(); io.Copy(c, c) }()
		}
	}()
	ip, port, _ := net.SplitHostPort(echo.Addr().String())
	r, e = b.api.SetNewForward(b.ctx, &pb.SetNewForwardRequest{IP: ip, Proto: "tcp", Ports: []string{port}, Notice: "echo test"})
	must(t, r, e)
	services, e := a.api.GetInfoForwards(a.ctx, &pb.GetInfoByNameRequest{Name: peer.Name})
	if e != nil || len(services.List) != 1 {
		t.Fatalf("remote discovery: %v %v", services, e)
	}
	occupied, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer occupied.Close()
	occupiedRequest := &pb.OpenForwardRequest{TargetName: peer.Name, ForwardName: services.List[0].Name, ListenAddr: occupied.Addr().String()}
	_, err = a.api.OpenForward(a.ctx, occupiedRequest)
	if status.Code(err) != codes.FailedPrecondition || !strings.Contains(err.Error(), "对端未获准在此地址和端口监听") {
		t.Fatalf("expected the forwarding permission gate: %v", err)
	}
	grantForwardPermission(t, a, b, JettyNat.CapabilityForwardListen, occupiedRequest.ListenAddr, "tcp")
	_, err = a.api.OpenForward(a.ctx, occupiedRequest)
	occupied.Close()
	if status.Code(err) != codes.FailedPrecondition || !strings.Contains(err.Error(), "bind:") {
		t.Fatalf("expected the occupied port to fail at bind: %v", err)
	}
	_, listenPort, _ := net.SplitHostPort(freeTCP(t))
	listen := net.JoinHostPort("0.0.0.0", listenPort)
	grantForwarding(t, a, b, listen, echo.Addr().String(), "tcp")
	// Connect through a real interface rather than loopback when the test
	// host has a LAN address. A loopback-only bind must fail this round trip.
	interfaceIP := "127.0.0.1"
	addresses, err := net.InterfaceAddrs()
	if err != nil {
		t.Fatal(err)
	}
	for _, address := range addresses {
		if ip, ok := address.(*net.IPNet); ok && ip.IP.To4() != nil && ip.IP.IsGlobalUnicast() {
			interfaceIP = ip.IP.String()
			break
		}
	}
	t.Logf("testing wildcard TCP mapping through interface %s", interfaceIP)
	r, e = a.api.OpenForward(a.ctx, &pb.OpenForwardRequest{TargetName: peer.Name, ForwardName: services.List[0].Name, ListenAddr: listen})
	must(t, r, e)
	var socket net.Conn
	for i := 0; i < 30; i++ {
		socket, e = net.DialTimeout("tcp", net.JoinHostPort(interfaceIP, listenPort), 100*time.Millisecond)
		if e == nil {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if e != nil {
		t.Fatal(e)
	}
	defer socket.Close()
	socket.SetDeadline(time.Now().Add(5 * time.Second))
	payload := "Gullix desktop integration"
	if _, e = io.WriteString(socket, payload); e != nil {
		t.Fatal(e)
	}
	reply := make([]byte, len(payload))
	if _, e = io.ReadFull(socket, reply); e != nil {
		t.Fatal(e)
	}
	if string(reply) != payload {
		t.Fatal("TCP payload mismatch")
	}
	// The GUI distinguishes consumer mappings from published services using Master.
	active, e := a.api.GetOnForwardServers(a.ctx, &pb.GetOnForwardServersRequest{})
	if e != nil {
		t.Fatal(e)
	}
	if len(active.List) != 1 || !active.List[0].Master || active.List[0].RAddr != listen {
		t.Fatalf("consumer-side mapping incorrect: %v", active)
	}
	r, e = a.api.StopOnForwardServer(a.ctx, &pb.StopOnForwardServerRequest{InfoName: peer.Name, ForwardName: services.List[0].Name})
	must(t, r, e)
	// UDP services use a separate packet-framing path and need a real round trip too.
	udpEcho, e := net.ListenPacket("udp", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	defer udpEcho.Close()
	go func() {
		buf := make([]byte, 2048)
		for {
			n, addr, e := udpEcho.ReadFrom(buf)
			if e != nil {
				return
			}
			udpEcho.WriteTo(buf[:n], addr)
		}
	}()
	udpIP, udpPort, _ := net.SplitHostPort(udpEcho.LocalAddr().String())
	r, e = b.api.SetNewForward(b.ctx, &pb.SetNewForwardRequest{IP: udpIP, Proto: "udp", Ports: []string{udpPort}, Notice: "udp echo test"})
	must(t, r, e)
	services, e = a.api.GetInfoForwards(a.ctx, &pb.GetInfoByNameRequest{Name: peer.Name})
	if e != nil {
		t.Fatal(e)
	}
	var udpService string
	for _, v := range services.List {
		if v.Proto == "udp" {
			udpService = v.Name
		}
	}
	if udpService == "" {
		t.Fatal("UDP service not discovered")
	}
	udpSlot, e := net.ListenPacket("udp", net.JoinHostPort(interfaceIP, "0"))
	if e != nil {
		t.Fatal(e)
	}
	udpListen := udpSlot.LocalAddr().String()
	udpSlot.Close()
	grantForwarding(t, a, b, udpListen, udpEcho.LocalAddr().String(), "udp")
	r, e = a.api.OpenForward(a.ctx, &pb.OpenForwardRequest{TargetName: peer.Name, ForwardName: udpService, ListenAddr: udpListen})
	must(t, r, e)
	packet, e := net.Dial("udp", udpListen)
	if e != nil {
		t.Fatal(e)
	}
	defer packet.Close()
	packet.SetDeadline(time.Now().Add(5 * time.Second))
	if _, e = packet.Write([]byte("Gullix UDP")); e != nil {
		t.Fatal(e)
	}
	datagram := make([]byte, 64)
	n, e := packet.Read(datagram)
	if e != nil {
		t.Fatal(e)
	}
	if string(datagram[:n]) != "Gullix UDP" {
		t.Fatal("UDP payload mismatch")
	}
	r, e = a.api.StopOnForwardServer(a.ctx, &pb.StopOnForwardServerRequest{InfoName: peer.Name, ForwardName: udpService})
	must(t, r, e)
	r, e = b.api.DeleteForward(b.ctx, &pb.DeleteForwardServerRequest{ForwardName: []string{udpService, services.List[0].Name}})
	must(t, r, e)
	// Name-only saves preserve the rest of the configuration and take effect on restart.
	config, e := a.api.GetCoreConfig(a.ctx, &pb.GetCoreConfigRequest{})
	if e != nil {
		t.Fatal(e)
	}
	config.Data.Name = "设备A新名称"
	r, e = a.api.UpdateConfig(a.ctx, &pb.UpdateConfigRequest{Data: config.Data})
	must(t, r, e)
	if !strings.Contains(r.Message, "重启") {
		t.Fatal("missing restart semantics")
	}
	for _, n := range []*node{a, b} {
		r, e = n.api.CloseCore(n.ctx, &pb.GetAllConnectionsRequest{})
		must(t, r, e)
		select {
		case <-n.done:
			if n.waitErr != nil {
				t.Fatal(n.waitErr)
			}
		case <-time.After(8 * time.Second):
			t.Fatal("core did not exit after CloseCore")
		}
	}
}
