//go:build !windows

package JettyNat

import "os"

func replaceWhitelistFile(temporary, destination string) error {
	if info, err := os.Stat(destination); err == nil {
		if err := os.Chmod(temporary, info.Mode().Perm()); err != nil {
			return err
		}
	} else if !os.IsNotExist(err) {
		return err
	}
	return os.Rename(temporary, destination)
}
