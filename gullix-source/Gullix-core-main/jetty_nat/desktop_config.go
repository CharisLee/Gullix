package JettyNat

import (
	"core/devicename"
	"encoding/hex"
	"errors"
	"gopkg.in/ini.v1"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

var desktopConfigMu sync.Mutex

// TrustPeer persists before publishing the updated map to authentication readers.
func (a *AppConfig) TrustPeer(key, label string, remove bool) error {
	decoded, err := hex.DecodeString(key)
	if err != nil || len(decoded) != 32 {
		return errors.New("需要 64 位十六进制设备公钥")
	}
	key = strings.ToLower(key)
	if strings.ContainsAny(label, "\r\n\x00=") {
		return errors.New("备注包含无效字符")
	}
	desktopConfigMu.Lock()
	defer desktopConfigMu.Unlock()
	a.mu.Lock()
	if !remove && a.peerBlocks[key].active(time.Now()) {
		a.mu.Unlock()
		return errors.New("请先解除设备屏蔽")
	}
	if remove {
		nextPermissions := clonePeerPermissions(a.PeerPermissions)
		permission := nextPermissions[key]
		permission = PeerPermission{
			DenyAccountTUN:     permission.DenyAccountTUN,
			DenyAccountForward: permission.DenyAccountForward,
		}
		if permissionEmpty(permission) {
			delete(nextPermissions, key)
		} else {
			nextPermissions[key] = permission
		}
		if err := SavePeerPermissions(PeerPermissionsPath, nextPermissions); err != nil {
			a.mu.Unlock()
			return err
		}
		a.PeerPermissions = nextPermissions
	}
	next := make(map[string]string, len(a.Whitelist)+1)
	for k, v := range a.Whitelist {
		next[k] = v
	}
	if remove {
		delete(next, key)
	} else {
		next[key] = label
	}
	if err := SaveWhitelist(WhiteListPath, next); err != nil {
		a.mu.Unlock()
		if remove {
			a.EnforcePeerPermissions(key)
		}
		return err
	}
	a.Whitelist = next
	a.mu.Unlock()
	if remove {
		a.EnforcePeerPermissions(key)
	}
	return nil
}

// SaveDesktopName deliberately updates only the displayed name. Identity, IPC keys,
// lighthouse and unknown INI fields are preserved; it takes effect on next startup.
func SaveDesktopName(name string) error {
	if !devicename.Valid(name) {
		return errors.New("设备名称无效")
	}
	return SaveDesktopSettings(name, nil)
}

func SaveDesktopSettings(name string, tunOn *bool) error {
	if name != "" && !devicename.Valid(name) {
		return errors.New("设备名称无效")
	}
	desktopConfigMu.Lock()
	defer desktopConfigMu.Unlock()
	cfg, err := ini.Load(ConfigPath)
	if err != nil {
		return errors.New("配置无法读取")
	}
	if name != "" {
		key := cfg.Section("CommonConfig").Key("name")
		_, currentTag, tagged := strings.Cut(key.String(), "#")
		base, requestedTag, suppliedTag := strings.Cut(name, "#")
		if suppliedTag && (!tagged || requestedTag != currentTag) {
			return errors.New("账号标签固定，只能更改设备名称前缀")
		}
		if tagged {
			name = base + "#" + currentTag
		}
		if !devicename.Valid(base) || !devicename.Valid(name) {
			return errors.New("设备名称无效")
		}
		key.SetValue(name)
	}
	if tunOn != nil {
		cfg.Section("TunConfig").Key("On").SetValue(strconv.FormatBool(*tunOn))
	}
	tmp := ConfigPath + ".desktop.tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	_, err = cfg.WriteTo(f)
	if err == nil {
		err = f.Sync()
	}
	ce := f.Close()
	if err == nil {
		err = ce
	}
	if err != nil {
		os.Remove(tmp)
		return err
	}
	if err = os.Rename(tmp, ConfigPath); err != nil {
		os.Remove(tmp)
	}
	return err
}
