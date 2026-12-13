package JettyNat

import (
	"strings"
	"testing"
	"time"
)

func TestAccountPeerDefaultsAndOverrides(t *testing.T) {
	t.Chdir(t.TempDir())
	key := strings.Repeat("ef", 32)
	cfg := &AppConfig{
		accountPeers:      map[string]string{key: "account peer"},
		accountPeersUntil: time.Now().Add(time.Minute),
	}
	service := &ForwardServer{Name: "published", LAddr: "127.0.0.1:8080", Proto: "tcp"}
	m := &NatInfoManager{Config: cfg, ForwardServer: map[string]*ForwardServer{service.Name: service}}
	forward := &Forward{Name: service.Name, Info: ForwardInfo{LAddr: service.LAddr, RAddr: "127.0.0.1:15000", Proto: service.Proto}}
	permission, publishedForward, known := cfg.PeerPermissionSnapshot(key)
	if !known || !permission.TunJoin || !publishedForward || !cfg.AllowsTunJoin(key) || !m.allowsForwardDial(key, forward) {
		t.Fatal("same-account defaults were not available")
	}
	if cfg.allowsForwardListen(key, forward) {
		t.Fatal("an unsolicited listener was allowed")
	}
	forward.requested = true
	if !cfg.allowsForwardListen(key, forward) {
		t.Fatal("a locally requested mapping was denied")
	}
	forward.Info.LAddr = "127.0.0.1:8081"
	if m.allowsForwardDial(key, forward) {
		t.Fatal("an unpublished target was allowed")
	}
	forward.Info.LAddr = service.LAddr

	for _, capability := range []string{CapabilityTunJoin, CapabilityPublishedForward} {
		if err := cfg.SetPeerPermission(key, capability, ForwardPermissionRule{}, true); err != nil {
			t.Fatal(err)
		}
	}
	loaded, err := LoadPeerPermissions(PeerPermissionsPath)
	if err != nil || !loaded[key].DenyAccountTUN || !loaded[key].DenyAccountForward {
		t.Fatalf("disabled defaults were not persisted: %v, %v", loaded, err)
	}
	if cfg.AllowsTunJoin(key) || m.allowsForwardDial(key, forward) || cfg.allowsForwardListen(key, forward) {
		t.Fatal("disabled defaults were still allowed")
	}
	for _, capability := range []string{CapabilityTunJoin, CapabilityPublishedForward} {
		if err := cfg.SetPeerPermission(key, capability, ForwardPermissionRule{}, false); err != nil {
			t.Fatal(err)
		}
	}
	if !cfg.AllowsTunJoin(key) || !m.allowsForwardDial(key, forward) || !cfg.allowsForwardListen(key, forward) {
		t.Fatal("the defaults could not be restored")
	}
	cfg.accountPeersUntil = time.Now().Add(-time.Second)
	if cfg.AllowsTunJoin(key) || m.allowsForwardDial(key, forward) || cfg.allowsForwardListen(key, forward) {
		t.Fatal("expired account trust retained default permissions")
	}
}

func TestPeerPermissionsRequireWhitelistAndMatchForwardScope(t *testing.T) {
	key := strings.Repeat("ab", 32)
	cfg := &AppConfig{
		Whitelist: map[string]string{key: "peer"},
		PeerPermissions: map[string]PeerPermission{
			key: {
				TunJoin:       true,
				ForwardListen: []ForwardPermissionRule{{Network: "127.0.0.0/8", Protocol: "tcp", PortStart: 8000, PortEnd: 8100}},
				ForwardDial:   []ForwardPermissionRule{{Network: "10.20.0.0/16", Protocol: "any", PortStart: 443, PortEnd: 443}},
			},
		},
	}
	if !cfg.AllowsTunJoin(key) || !cfg.AllowsForward(key, CapabilityForwardListen, "127.0.0.1:8080", "tcp") {
		t.Fatal("expected granted permissions to allow the matching operations")
	}
	for _, endpoint := range []string{"127.0.0.1:8101", "127.0.0.1:8080"} {
		protocol := "tcp"
		if endpoint == "127.0.0.1:8080" {
			protocol = "udp"
		}
		if cfg.AllowsForward(key, CapabilityForwardListen, endpoint, protocol) {
			t.Fatalf("unexpected listener permission for %s/%s", endpoint, protocol)
		}
	}
	if !cfg.AllowsForward(key, CapabilityForwardDial, "10.20.1.3:443", "udp") {
		t.Fatal("any-protocol target rule was not honored")
	}
	if cfg.AllowsForward(key, CapabilityForwardDial, "169.254.169.254:443", "tcp") {
		t.Fatal("target outside the granted network was allowed")
	}
	delete(cfg.Whitelist, key)
	if cfg.AllowsTunJoin(key) || cfg.AllowsForward(key, CapabilityForwardListen, "127.0.0.1:8080", "tcp") {
		t.Fatal("a non-whitelisted peer retained feature permissions")
	}
}

func TestPeerPermissionMutationPersistsAndTrustRemovalClearsIt(t *testing.T) {
	t.Chdir(t.TempDir())
	key := strings.Repeat("cd", 32)
	cfg := &AppConfig{Whitelist: map[string]string{key: "peer"}}
	rule := ForwardPermissionRule{Network: "192.168.1.0/24", Protocol: "tcp", PortStart: 80, PortEnd: 80}
	if err := cfg.SetPeerPermission(key, CapabilityForwardDial, rule, false); err != nil {
		t.Fatal(err)
	}
	loaded, err := LoadPeerPermissions(PeerPermissionsPath)
	if err != nil || len(loaded[key].ForwardDial) != 1 {
		t.Fatalf("permission was not persisted: %#v, %v", loaded, err)
	}
	if err := cfg.TrustPeer(key, "", true); err != nil {
		t.Fatal(err)
	}
	loaded, err = LoadPeerPermissions(PeerPermissionsPath)
	if err != nil || len(loaded) != 0 {
		t.Fatalf("trust removal left stale permissions: %#v, %v", loaded, err)
	}
}
