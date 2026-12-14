//go:build !windows

package JettyNat

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestWhitelistPreservesExistingPermissions(t *testing.T) {
	path := filepath.Join(t.TempDir(), "whitelist")
	key := strings.Repeat("d", 64)
	if err := SaveWhitelist(path, map[string]string{key: "before"}); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(path, 0640); err != nil {
		t.Fatal(err)
	}
	if err := SaveWhitelist(path, map[string]string{key: "after"}); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil || info.Mode().Perm() != 0640 {
		t.Fatalf("permissions changed: %v", err)
	}
}

func TestWhitelistOpenReaderKeepsOriginalSnapshot(t *testing.T) {
	path := filepath.Join(t.TempDir(), "whitelist")
	key := strings.Repeat("e", 64)
	if err := SaveWhitelist(path, map[string]string{key: "before"}); err != nil {
		t.Fatal(err)
	}
	reader, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	if err := SaveWhitelist(path, map[string]string{key: "after"}); err != nil {
		t.Fatal(err)
	}
	buffer := make([]byte, 4096)
	count, err := reader.Read(buffer)
	if err != nil || !strings.Contains(string(buffer[:count]), "before") {
		t.Fatal("open reader snapshot changed")
	}
	saved, err := LoadWhitelist(path)
	if err != nil || saved[key] != "after" {
		t.Fatal("replacement was not visible to new readers")
	}
}
