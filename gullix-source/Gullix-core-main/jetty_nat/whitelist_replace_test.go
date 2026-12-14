package JettyNat

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestWhitelistConcurrentSavesOwnTheirTemporaryFiles(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "whitelist")
	foreign := path + ".tmp"
	if err := os.WriteFile(foreign, []byte("not owned by this save"), 0600); err != nil {
		t.Fatal(err)
	}
	var workers sync.WaitGroup
	errors := make(chan error, 8)
	key := strings.Repeat("a", 64)
	for worker := 0; worker < 8; worker++ {
		workers.Add(1)
		go func(id int) {
			defer workers.Done()
			for version := 0; version < 4; version++ {
				if err := SaveWhitelist(path, map[string]string{key: fmt.Sprintf("writer-%d-%d", id, version)}); err != nil {
					errors <- err
					return
				}
			}
		}(worker)
	}
	workers.Wait()
	close(errors)
	for err := range errors {
		t.Error(err)
	}
	saved, err := LoadWhitelist(path)
	if err != nil || len(saved) != 1 || !strings.HasPrefix(saved[key], "writer-") {
		t.Fatalf("incomplete saved map: %v", err)
	}
	data, err := os.ReadFile(foreign)
	if err != nil || string(data) != "not owned by this save" {
		t.Fatal("save modified a foreign temporary file")
	}
	entries, err := os.ReadDir(dir)
	if err != nil || len(entries) != 2 {
		t.Fatalf("owned temporary files leaked: %v", err)
	}
}
