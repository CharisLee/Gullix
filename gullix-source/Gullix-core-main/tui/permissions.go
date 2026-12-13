package tui

import (
	"strconv"
	"strings"

	pb "core/core_grpc"
	JettyNat "core/jetty_nat"
)

type permissionInventory struct {
	key    string
	grants []*pb.PeerPermissionGrant
}

func (m *terminal) peerPermissionRow(inventory *permissionInventory) row {
	l := m.prefs.Language
	key := inventory.key
	label := ""
	if m.snapshot != nil {
		label = m.snapshot.config.GetWhitelist()[key]
	}
	peer := peerName(label, key)
	tunGranted := false
	var revocations []choice
	for _, grant := range inventory.grants {
		if grant.GetCapability() == JettyNat.CapabilityTunJoin {
			tunGranted = true
			continue
		}
		if grant.GetCapability() == JettyNat.CapabilityPublishedForward {
			item := m.option("revoke", []string{key, JettyNat.CapabilityPublishedForward}, true)
			item.label = l.text("撤销已发布服务的默认转发权限", "Revoke default forwarding for published services")
			revocations = append(revocations, item)
			continue
		}
		ports := strconv.FormatUint(uint64(grant.GetPortStart()), 10)
		if grant.GetPortEnd() != grant.GetPortStart() {
			ports += "-" + strconv.FormatUint(uint64(grant.GetPortEnd()), 10)
		}
		scope := grant.GetNetwork() + " · " + strings.ToUpper(grant.GetProtocol()) + " · " + ports
		args := []string{key, grant.GetCapability(), grant.GetNetwork(), grant.GetProtocol(), ports}
		item := m.option("revoke", args, true)
		item.label = l.format("撤销%s · %s", "Revoke %s · %s", forwardCapability(l, grant.GetCapability()), scope)
		revocations = append(revocations, item)
	}
	tun := m.option("grant", []string{key, JettyNat.CapabilityTunJoin}, true)
	tun.label = l.text("授予 TUN 组网权限", "Allow TUN networking")
	if tunGranted {
		tun = m.option("revoke", []string{key, JettyNat.CapabilityTunJoin}, true)
		tun.label = l.text("撤销 TUN 组网权限", "Revoke TUN networking")
	}
	choices := []choice{tun}
	for _, capability := range []string{JettyNat.CapabilityForwardListen, JettyNat.CapabilityForwardDial} {
		item := m.option("grant", []string{key, capability}, false)
		item.label = l.format("授予%s权限", "Allow %s", forwardCapability(l, capability))
		choices = append(choices, item)
	}
	return row{
		id: key, name: l.format("设备权限 · %s", "Device permissions · %s", peer),
		choices: append(choices, revocations...),
	}
}

func forwardCapability(l language, capability string) string {
	switch capability {
	case JettyNat.CapabilityForwardListen:
		return l.text("在本机监听", "listening on this device")
	case JettyNat.CapabilityForwardDial:
		return l.text("连接本机侧目标", "connecting to a target from this device")
	default:
		return capability
	}
}
