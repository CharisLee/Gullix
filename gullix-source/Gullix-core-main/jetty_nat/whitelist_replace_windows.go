//go:build windows

package JettyNat

import (
	"core/logger"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"unsafe"

	"golang.org/x/sys/windows"
)

var whitelistReplaceFileProc = windows.NewLazySystemDLL("kernel32.dll").NewProc("ReplaceFileW")

func whitelistWindowsPath(path string) (*uint16, error) {
	absolute, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	if !strings.HasPrefix(absolute, `\\?\`) {
		if strings.HasPrefix(absolute, `\\`) {
			absolute = `\\?\UNC\` + strings.TrimPrefix(absolute, `\\`)
		} else {
			absolute = `\\?\` + absolute
		}
	}
	return windows.UTF16PtrFromString(absolute)
}

func replaceWhitelistFile(temporary, destination string) error {
	return replaceWhitelistFileWith(temporary, destination, callWhitelistReplaceFile)
}

func replaceWhitelistFileWith(temporary, destination string, replaceExisting func(target, source, recovery *uint16) error) error {
	source, err := whitelistWindowsPath(temporary)
	if err != nil {
		return err
	}
	target, err := whitelistWindowsPath(destination)
	if err != nil {
		return err
	}
	if _, err := os.Stat(destination); os.IsNotExist(err) {
		// No replace flag: a concurrently created destination must not be overwritten.
		return windows.MoveFileEx(source, target, windows.MOVEFILE_WRITE_THROUGH)
	} else if err != nil {
		return err
	}
	backup, err := os.CreateTemp(filepath.Dir(destination), "."+filepath.Base(destination)+"-recovery-*")
	if err != nil {
		return err
	}
	backupName := backup.Name()
	if err := backup.Close(); err != nil {
		return err
	}
	if err := os.Remove(backupName); err != nil {
		return err
	}
	recovery, err := whitelistWindowsPath(backupName)
	if err != nil {
		return err
	}
	if err := replaceExisting(target, source, recovery); err != nil {
		replaceErr := os.NewSyscallError("ReplaceFileW", err)
		if errors.Is(err, windows.ERROR_UNABLE_TO_MOVE_REPLACEMENT_2) {
			// The original has been moved to recovery. Restore it only if the
			// destination is still absent, keeping the backup if restoration fails.
			if restoreErr := windows.MoveFileEx(recovery, target, windows.MOVEFILE_WRITE_THROUGH); restoreErr != nil {
				return fmt.Errorf("%w; whitelist recovery file: %s; restore failed: %w", replaceErr, backupName, restoreErr)
			}
			return replaceErr
		}
		if _, err := os.Stat(backupName); err == nil {
			return fmt.Errorf("%w; whitelist recovery file: %s", replaceErr, backupName)
		}
		return replaceErr
	}
	cleanupWhitelistRecovery(backupName)
	return nil
}

func callWhitelistReplaceFile(target, source, recovery *uint16) error {
	// Zero flags preserve ACL/metadata and do not suppress merge errors.
	result, _, err := whitelistReplaceFileProc.Call(uintptr(unsafe.Pointer(target)), uintptr(unsafe.Pointer(source)), uintptr(unsafe.Pointer(recovery)), 0, 0, 0)
	if result == 0 {
		return err
	}
	return nil
}

func cleanupWhitelistRecovery(path string) {
	if err := os.Remove(path); err != nil {
		// Replacement already committed. Do not report a failed save to TrustPeer
		// after persistence succeeded; keep recovery evidence and report cleanup.
		logger.Sugar.Warnw("whitelist replaced; recovery cleanup failed", "path", path, "error", err)
	}
}
