//go:build windows

package integration

import (
	"bytes"
	pb "core/core_grpc"
	"golang.org/x/sys/windows"
	"google.golang.org/grpc/status"
	"gopkg.in/ini.v1"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPrivateLighthouseWhitelistSharedReader(t *testing.T) {
	binary := os.Getenv("GULLIX_TEST_BINARY")
	if binary == "" {
		t.Skip("set GULLIX_TEST_BINARY for process integration")
	}
	lighthouse := startNode(t, binary, "owned-private-lighthouse", func(c *ini.File) {
		c.Section("LighthouseConfig").Key("Serve").SetValue("true")
		c.Section("CommonConfig").Key("WhiteListMode").SetValue("false")
		c.Section("ForwardConfig").Key("On").SetValue("false")
	})
	path := filepath.Join(lighthouse.directory, "config", "whitelist")
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	wide, err := windows.UTF16PtrFromString(path)
	if err != nil {
		t.Fatal(err)
	}
	h, err := windows.CreateFile(wide, windows.GENERIC_READ, windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE|windows.FILE_SHARE_DELETE, nil, windows.OPEN_EXISTING, windows.FILE_ATTRIBUTE_NORMAL, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer func() {
		if h != windows.InvalidHandle {
			windows.CloseHandle(h)
		}
	}()
	key := strings.Repeat("b", 64)
	response, callError := lighthouse.api.TrustPeer(lighthouse.ctx, &pb.TrustPeerRequest{PublicKey: key, Label: "owned cooperative reader"})
	t.Logf("real private lighthouse pubkey=%s address=%s holderPID=%d share=0x7 RPC=%s", lighthouse.pub, lighthouse.udp, os.Getpid(), status.Code(callError))
	if callError != nil {
		after, readError := os.ReadFile(path)
		if readError != nil || !bytes.Equal(before, after) {
			t.Fatal("failed TrustPeer modified original whitelist")
		}
		t.Errorf("actual private lighthouse TrustPeer replacement requirement failed: %v", callError)
	} else if !response.GetSuccess() {
		t.Error("TrustPeer returned unsuccessful response")
	} else {
		persisted, readError := os.ReadFile(path)
		if readError != nil || !bytes.Contains(persisted, []byte(key+" = owned cooperative reader")) {
			t.Fatalf("successful TrustPeer did not persist while the cooperative reader remained open: %v", readError)
		}
		t.Log("new trust persisted while the cooperative read handle remained open")
	}
	if err := windows.CloseHandle(h); err != nil {
		t.Fatal(err)
	}
	h = windows.InvalidHandle
	response, err = lighthouse.api.TrustPeer(lighthouse.ctx, &pb.TrustPeerRequest{PublicKey: key, Label: "same path after release"})
	if err != nil || !response.GetSuccess() {
		t.Fatalf("exact holder released but TrustPeer failed: %v", err)
	}
	saved, err := os.ReadFile(path)
	if err != nil || !bytes.Contains(saved, []byte(key)) {
		t.Fatal("post-release trust did not persist")
	}
	t.Log("same actual RPC and path succeed after exact handle release")
}
