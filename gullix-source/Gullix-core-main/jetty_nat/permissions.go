package JettyNat

import (
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

const PeerPermissionsPath = "./config/peer-permissions.json"

const (
	CapabilityTunJoin          = "tun.join"
	CapabilityForwardListen    = "forward.listen"
	CapabilityForwardDial      = "forward.dial"
	CapabilityPublishedForward = "forward.published"
)

type ForwardPermissionRule struct {
	Network   string `json:"network"`
	Protocol  string `json:"protocol"`
	PortStart uint16 `json:"port_start"`
	PortEnd   uint16 `json:"port_end"`
}

type PeerPermission struct {
	TunJoin            bool                    `json:"tun_join,omitempty"`
	ForwardListen      []ForwardPermissionRule `json:"forward_listen,omitempty"`
	ForwardDial        []ForwardPermissionRule `json:"forward_dial,omitempty"`
	DenyAccountTUN     bool                    `json:"deny_account_tun,omitempty"`
	DenyAccountForward bool                    `json:"deny_account_forward,omitempty"`
}

func LoadPeerPermissions(path string) (map[string]PeerPermission, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return map[string]PeerPermission{}, nil
		}
		return nil, err
	}
	permissions := make(map[string]PeerPermission)
	if err := json.Unmarshal(data, &permissions); err != nil {
		return nil, fmt.Errorf("读取对端权限配置失败: %w", err)
	}
	for key, permission := range permissions {
		decoded, err := hex.DecodeString(key)
		if err != nil || len(decoded) != 32 || strings.ToLower(key) != key {
			return nil, errors.New("对端权限配置包含无效公钥")
		}
		if err := validatePermissionRules(permission); err != nil {
			return nil, fmt.Errorf("对端权限配置 %s 无效: %w", key, err)
		}
	}
	return permissions, nil
}

func validatePermissionRules(permission PeerPermission) error {
	for _, rule := range append(append([]ForwardPermissionRule{}, permission.ForwardListen...), permission.ForwardDial...) {
		if _, err := normalizeForwardPermissionRule(rule); err != nil {
			return err
		}
	}
	return nil
}

func normalizeForwardPermissionRule(rule ForwardPermissionRule) (ForwardPermissionRule, error) {
	prefix, err := netip.ParsePrefix(rule.Network)
	if err != nil || !prefix.IsValid() {
		if addr, addrErr := netip.ParseAddr(rule.Network); addrErr == nil {
			prefix = netip.PrefixFrom(addr, addr.BitLen())
		} else {
			return ForwardPermissionRule{}, errors.New("地址范围必须是 IP 或 CIDR")
		}
	}
	if rule.Protocol != "tcp" && rule.Protocol != "udp" && rule.Protocol != "any" {
		return ForwardPermissionRule{}, errors.New("协议必须是 tcp、udp 或 any")
	}
	if rule.PortStart == 0 || rule.PortEnd < rule.PortStart {
		return ForwardPermissionRule{}, errors.New("端口范围无效，允许范围为 1–65535")
	}
	return ForwardPermissionRule{
		Network: prefix.Masked().String(), Protocol: rule.Protocol,
		PortStart: rule.PortStart, PortEnd: rule.PortEnd,
	}, nil
}

func SavePeerPermissions(path string, permissions map[string]PeerPermission) error {
	data, err := json.MarshalIndent(permissions, "", "  ")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
	tmp := path + ".tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err == nil {
		err = closeErr
	}
	if err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}

func (a *AppConfig) SetPeerPermission(key, capability string, rule ForwardPermissionRule, remove bool) error {
	decoded, err := hex.DecodeString(key)
	if err != nil || len(decoded) != 32 {
		return errors.New("需要 64 位十六进制设备公钥")
	}
	key = strings.ToLower(key)
	switch capability {
	case CapabilityTunJoin, CapabilityPublishedForward:
		if rule != (ForwardPermissionRule{}) {
			return errors.New("此权限不接受地址、协议或端口范围")
		}
	case CapabilityForwardListen, CapabilityForwardDial:
		rule, err = normalizeForwardPermissionRule(rule)
		if err != nil {
			return err
		}
	default:
		return errors.New("未知的功能权限")
	}

	desktopConfigMu.Lock()
	defer desktopConfigMu.Unlock()
	a.mu.Lock()
	defer a.mu.Unlock()
	if !a.isKeyAllowedLocked(key) {
		return errors.New("只有已信任或同账号设备可以设置功能权限")
	}
	next := clonePeerPermissions(a.PeerPermissions)
	permission := next[key]
	switch capability {
	case CapabilityTunJoin:
		_, manuallyTrusted := a.Whitelist[key]
		permission.TunJoin = !remove && manuallyTrusted
		permission.DenyAccountTUN = remove && (a.isAccountPeerLocked(key) || permission.DenyAccountTUN)
	case CapabilityPublishedForward:
		if !a.isAccountPeerLocked(key) {
			return errors.New("只有同账号设备可以设置已发布服务的默认转发权限")
		}
		permission.DenyAccountForward = remove
	case CapabilityForwardListen:
		permission.ForwardListen = updatePermissionRules(permission.ForwardListen, rule, remove)
	case CapabilityForwardDial:
		permission.ForwardDial = updatePermissionRules(permission.ForwardDial, rule, remove)
	}
	if permissionEmpty(permission) {
		delete(next, key)
	} else {
		next[key] = permission
	}
	if err := SavePeerPermissions(PeerPermissionsPath, next); err != nil {
		return err
	}
	a.PeerPermissions = next
	return nil
}

func (a *AppConfig) PeerPermissionSnapshot(key string) (permission PeerPermission, publishedForward, known bool) {
	a.mu.RLock()
	defer a.mu.RUnlock()
	accountPeer := a.isAccountPeerLocked(key)
	_, manuallyTrusted := a.Whitelist[key]
	if !manuallyTrusted && !accountPeer {
		return PeerPermission{}, false, false
	}
	permission = clonePeerPermission(a.PeerPermissions[key])
	permission.TunJoin = permission.TunJoin || accountPeer && !permission.DenyAccountTUN
	return permission, accountPeer && !permission.DenyAccountForward, true
}

func (a *AppConfig) PeerPermissionList() map[string]PeerPermission {
	a.mu.RLock()
	defer a.mu.RUnlock()
	return clonePeerPermissions(a.PeerPermissions)
}

func (a *AppConfig) AllowsTunJoin(key string) bool {
	a.mu.RLock()
	defer a.mu.RUnlock()
	permission := a.PeerPermissions[key]
	return a.isKeyAllowedLocked(key) && (permission.TunJoin || a.isAccountPeerLocked(key) && !permission.DenyAccountTUN)
}

func (a *AppConfig) allowsPublishedForward(key string) bool {
	a.mu.RLock()
	defer a.mu.RUnlock()
	return a.isAccountPeerLocked(key) && !a.PeerPermissions[key].DenyAccountForward
}

func (a *AppConfig) AllowsForward(key, capability, endpoint, protocol string) bool {
	addr, err := netip.ParseAddrPort(endpoint)
	if err != nil || addr.Port() == 0 {
		return false
	}
	a.mu.RLock()
	defer a.mu.RUnlock()
	if !a.isKeyAllowedLocked(key) {
		return false
	}
	permission := a.PeerPermissions[key]
	var rules []ForwardPermissionRule
	switch capability {
	case CapabilityForwardListen:
		rules = permission.ForwardListen
	case CapabilityForwardDial:
		rules = permission.ForwardDial
	default:
		return false
	}
	for _, rule := range rules {
		prefix, err := netip.ParsePrefix(rule.Network)
		if err == nil && prefix.Contains(addr.Addr()) &&
			(rule.Protocol == "any" || rule.Protocol == protocol) &&
			uint16(addr.Port()) >= rule.PortStart && uint16(addr.Port()) <= rule.PortEnd {
			return true
		}
	}
	return false
}

func updatePermissionRules(rules []ForwardPermissionRule, rule ForwardPermissionRule, remove bool) []ForwardPermissionRule {
	next := make([]ForwardPermissionRule, 0, len(rules)+1)
	for _, existing := range rules {
		if existing != rule {
			next = append(next, existing)
		}
	}
	if !remove {
		next = append(next, rule)
	}
	sort.Slice(next, func(i, j int) bool {
		if next[i].Network != next[j].Network {
			return next[i].Network < next[j].Network
		}
		if next[i].Protocol != next[j].Protocol {
			return next[i].Protocol < next[j].Protocol
		}
		if next[i].PortStart != next[j].PortStart {
			return next[i].PortStart < next[j].PortStart
		}
		return next[i].PortEnd < next[j].PortEnd
	})
	return next
}

func clonePeerPermission(permission PeerPermission) PeerPermission {
	permission.ForwardListen = append([]ForwardPermissionRule(nil), permission.ForwardListen...)
	permission.ForwardDial = append([]ForwardPermissionRule(nil), permission.ForwardDial...)
	return permission
}

func clonePeerPermissions(permissions map[string]PeerPermission) map[string]PeerPermission {
	copy := make(map[string]PeerPermission, len(permissions))
	for key, permission := range permissions {
		copy[key] = clonePeerPermission(permission)
	}
	return copy
}

func permissionEmpty(permission PeerPermission) bool {
	return !permission.TunJoin && !permission.DenyAccountTUN && !permission.DenyAccountForward &&
		len(permission.ForwardListen) == 0 && len(permission.ForwardDial) == 0
}

func (a *AppConfig) allowsForwardListen(key string, forward *Forward) bool {
	return forward.requested && a.allowsPublishedForward(key) ||
		a.AllowsForward(key, CapabilityForwardListen, forward.Info.RAddr, forward.Info.Proto)
}

const maxRemoteForwardsPerPeer = 32

func (info *Info) StartRemoteForward(forward *Forward) error {
	if info == nil || forward == nil || !forward.Master {
		return errors.New("无效的对端转发请求")
	}
	if (forward.Info.Proto != "tcp" && forward.Info.Proto != "udp") || !IsValidIPPort(forward.Info.LAddr) || forward.Name == "" {
		return errors.New("对端转发参数无效")
	}
	listenAddress, err := netip.ParseAddrPort(forward.Info.RAddr)
	if err != nil || listenAddress.Port() == 0 {
		return errors.New("对端监听地址或端口无效")
	}
	if !info.peerAuthorized() {
		return errors.New("对端身份尚未准入")
	}
	info.remoteForwardMu.Lock()
	defer info.remoteForwardMu.Unlock()
	info.mu.Lock()
	forward.requested = info.requestedForwards[forward.Name] == forward.Info.RAddr
	info.mu.Unlock()
	cfg := NatInfoMgr.GetConfig()
	if cfg == nil || !cfg.allowsForwardListen(info.GetPubKey(), forward) {
		return errors.New("对端未获准在此地址和端口监听")
	}
	active := 0
	for _, current := range info.snapshotForwards() {
		if current.Master {
			active++
		}
	}
	if active >= maxRemoteForwardsPerPeer {
		return errors.New("此对端的运行时转发数量已达上限")
	}
	return info.StartForward(forward)
}

func (f *Forward) canDialTarget() bool {
	m := GetManager()
	return f.Target != nil && f.Target.peerAuthorized() && m != nil &&
		m.allowsForwardDial(f.Target.GetPubKey(), f)
}

func (m *NatInfoManager) allowsForwardDial(key string, forward *Forward) bool {
	if m.Config.AllowsForward(key, CapabilityForwardDial, forward.Info.LAddr, forward.Info.Proto) {
		return true
	}
	if !m.Config.allowsPublishedForward(key) {
		return false
	}
	service, ok := m.GetForwardServerByName(forward.Name)
	return ok && service.LAddr == forward.Info.LAddr && service.Proto == forward.Info.Proto
}

func (a *AppConfig) EnforcePeerPermissions(key string) {
	m := GetManager()
	if m == nil || m.Config != a {
		return
	}
	if peer, ok := m.GetInfoByPubKey(key); ok && peer != nil {
		m.tunMu.Lock()
		if !a.AllowsTunJoin(key) {
			peer.mu.Lock()
			tun := peer.tun
			peer.mu.Unlock()
			if tun != nil && tun.cancel != nil {
				tun.cancel()
			}
		}
		m.tunMu.Unlock()
		peer.remoteForwardMu.Lock()
		defer peer.remoteForwardMu.Unlock()
		for _, forward := range peer.snapshotForwards() {
			if forward.Master && !a.allowsForwardListen(key, forward) ||
				!forward.Master && !m.allowsForwardDial(key, forward) {
				forward.Stop()
			}
		}
	}
}
