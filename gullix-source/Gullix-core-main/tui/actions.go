package tui

import (
	"context"
	"errors"
	"maps"
	"slices"
	"strconv"
	"strings"
	"time"

	"core/account"
	pb "core/core_grpc"
	"core/desktopinit"
	JettyNat "core/jetty_nat"
)

type field struct {
	label            message
	initial          string
	optional, secret bool
}

func input(label message) field                { return field{label: label} }
func preset(label message, value string) field { return field{label: label, initial: value} }
func optional(label message) field             { return field{label: label, optional: true} }

type command struct {
	name    string
	title   message
	confirm bool
	fields  []field
}

var (
	deviceInput    = input(tr("设备名称或公钥", "Device name or public key"))
	publicKeyInput = input(tr("64 位设备公钥", "64-character device public key"))
	peerInput      = input(tr("对端设备名称或公钥", "Peer device name or public key"))
	noteInput      = optional(tr("备注", "Note"))
	toggleInput    = preset(literal("on / off"), "on")
	cardInput      = input(literal("core / network / traffic / peers / services / history / activity"))
)

var commands = []command{
	{"connect", tr("连接设备", "Connect to a device"), false, []field{
		input(tr("地址 host:port / [IPv6]:port 或 64 位设备公钥", "Address (host:port or [IPv6]:port) or 64-character device key")),
		optional(tr("指定对端公钥以校验身份并允许发现回退", "Expected peer key for identity verification and discovery fallback")),
	}},
	{"peer", tr("查询设备流量、丢包和详情", "Inspect device traffic, loss and details"), false, []field{deviceInput}},
	{"reconnect", tr("重新连接设备", "Reconnect to device"), false, []field{deviceInput}},
	{"disconnect", tr("断开设备", "Disconnect device"), true, []field{deviceInput}},
	{"remove", tr("断开并移除设备", "Disconnect and remove device"), true, []field{deviceInput}},
	{"trust", tr("永久信任设备", "Trust device permanently"), true, []field{publicKeyInput, noteInput}},
	{"untrust", tr("移除设备信任", "Remove device trust"), true, []field{publicKeyInput}},
	{"permissions", tr("管理设备权限", "Manage device permissions"), false, []field{publicKeyInput}},
	{"grant", tr("授予设备功能权限", "Grant a peer capability"), true, []field{
		publicKeyInput,
		input(tr("能力 tun.join / forward.listen / forward.dial", "Capability tun.join / forward.listen / forward.dial")),
		optional(tr("地址范围 IP 或 CIDR（TUN 留空）", "IP or CIDR scope (leave blank for TUN)")),
		optional(tr("协议 tcp / udp / any", "Protocol tcp / udp / any")),
		optional(tr("端口范围，如 8000-8100（TUN 留空）", "Port range, e.g. 8000-8100 (leave blank for TUN)")),
	}},
	{"revoke", tr("撤销设备功能权限", "Revoke a peer capability"), true, []field{
		publicKeyInput,
		input(tr("能力 tun.join / forward.listen / forward.dial", "Capability tun.join / forward.listen / forward.dial")),
		optional(tr("地址范围 IP 或 CIDR（TUN 留空）", "IP or CIDR scope (leave blank for TUN)")),
		optional(tr("协议 tcp / udp / any", "Protocol tcp / udp / any")),
		optional(tr("端口范围，如 8000-8100（TUN 留空）", "Port range, e.g. 8000-8100 (leave blank for TUN)")),
	}},
	{"block", tr("加入永久黑名单", "Block device permanently"), true, []field{publicKeyInput, noteInput}},
	{"pause", tr("屏蔽设备五分钟", "Block device for five minutes"), true, []field{publicKeyInput, noteInput}},
	{"unblock", tr("解除屏蔽", "Unblock device"), true, []field{publicKeyInput}},
	{"favorite", tr("切换收藏", "Toggle favorite"), false, []field{publicKeyInput}},
	{"hide-history", tr("从终端隐藏一条设备历史", "Hide device from terminal history"), true, []field{publicKeyInput}},
	{"restore-history", tr("恢复全部隐藏的历史", "Restore hidden connection history"), false, nil},
	{"peers", tr("查询对端相邻节点", "List neighboring nodes"), false, []field{deviceInput}},
	{"link", tr("请求两个已知节点建立连接", "Request a link between known nodes"), false, []field{
		input(tr("源设备名称或公钥", "Source device name or public key")),
		input(tr("目标设备公钥或地址", "Destination device key or address")),
	}},
	{"tun", tr("与指定设备建立 TUN 隧道", "Open a TUN tunnel to a device"), false, []field{deviceInput}},
	{"remote", tr("浏览设备发布的服务", "Browse services published by a device"), false, []field{deviceInput}},
	{"forward", tr("发布本机 TCP / UDP 服务", "Publish a local TCP / UDP service"), false, []field{
		preset(tr("协议 tcp / udp", "Protocol (tcp / udp)"), "tcp"),
		preset(tr("目标 IP", "Target IP"), "127.0.0.1"),
		noteInput,
		input(tr("端口，多个端口用 | 分隔", "Ports (separate multiple ports with |)")),
	}},
	{"unpublish", tr("停止发布服务", "Unpublish service"), true, []field{input(tr("服务名称", "Service name"))}},
	{"open", tr("把远端服务映射到本机", "Map a remote service locally"), false, []field{
		peerInput,
		input(tr("远端服务名称", "Remote service name")),
		preset(tr("本机监听地址（如 0.0.0.0:8080 或 [::]:8080）", "Local listen address (e.g. 0.0.0.0:8080 or [::]:8080)"), "127.0.0.1:8080"),
	}},
	{"close-forward", tr("停止服务映射", "Stop service mapping"), true, []field{peerInput, input(tr("映射名称", "Mapping name"))}},
	{"lighthouse", tr("连接自定义灯塔并校验公钥", "Connect to a custom lighthouse and verify its key"), true, []field{
		input(tr("灯塔地址 host:port", "Lighthouse address (host:port)")),
		input(tr("64 位灯塔公钥", "64-character lighthouse public key")),
		input(tr("灯塔名称", "Lighthouse name")),
	}},
	{"discovery", tr("设定自动灯塔发现", "Set automatic lighthouse discovery"), false, []field{toggleInput}},
	{"ipv6", tr("设定 IPv6 发现优先", "Set IPv6 discovery preference"), false, []field{toggleInput}},
	{"tun-mode", tr("设定本机 TUN 开关", "Enable or disable local TUN"), false, []field{toggleInput}},
	{"rename", tr("修改设备名称（重启核心后生效）", "Rename device (effective after core restart)"), false, []field{input(tr("新的设备名称", "New device name"))}},
	{"init", tr("创建本机设备身份", "Create a local device identity"), false, []field{input(tr("设备名称", "Device name"))}},
	{"activate", tr("导入官网激活 Key", "Import an activation key"), false, []field{{label: tr("GX1- 激活 Key（隐藏输入）", "GX1- activation key (hidden input)"), secret: true}}},
	{"account", tr("验证官网账号和设备绑定", "Verify account and device binding"), false, nil},
	{"start", tr("启动核心", "Start core"), false, nil},
	{"stop", tr("停止此终端启动的核心", "Stop the core started by this terminal"), true, nil},
	{"restart", tr("重启此终端管理的核心", "Restart the core managed by this terminal"), true, nil},
	{"autostart", tr("设定打开终端时启动核心", "Set core startup when opening the terminal"), false, []field{toggleInput}},
	{"overview", tr("调整总览卡片和显示顺序", "Reorder or toggle overview cards"), false, []field{cardInput, input(literal("up / down / toggle"))}},
	{"card-size", tr("调整总览卡片宽度和高度", "Resize overview cards"), false, []field{
		cardInput,
		preset(tr("宽度 half / wide / full", "Width (half / wide / full)"), "half"),
		preset(tr("高度 auto / compact / normal / tall", "Height (auto / compact / normal / tall)"), "auto"),
	}},
	{"overview-reset", tr("恢复总览默认设置", "Reset overview settings"), false, nil},
	{"layout", tr("设定总览布局", "Set overview layout"), false, []field{preset(literal("auto / stack / grid"), "auto")}},
	{"language", tr("界面语言", "Interface language"), false, []field{input(literal("zh-CN / en"))}},
	{checkUpdateCommand, tr("检查更新", "Check for updates"), false, nil},
	{"theme", tr("设定终端配色", "Set terminal theme"), false, []field{preset(literal("dark / light"), "dark")}},
	{"map", tr("打开连接拓扑", "Open connection topology"), false, nil},
	{"connections", tr("打开设备表", "Open device list"), false, nil},
	{"help", tr("显示键盘快捷键", "Show keyboard shortcuts"), false, nil},
	{"exit", tr("退出 Gullix TUI", "Quit Gullix TUI"), false, nil},
}

func lookupCommand(name string) *command {
	switch name {
	case "pubkey":
		name = "connect"
	case "topology":
		name = "map"
	case "quit", "q":
		name = "exit"
	}
	for i := range commands {
		if commands[i].name == name {
			return &commands[i]
		}
	}
	return nil
}

func checked(r *pb.BaseResponse, err error) (message, error) {
	if err != nil {
		return message{}, err
	}
	if !r.GetSuccess() {
		if r.GetMessage() == "" {
			return message{}, tr("核心拒绝操作", "The core rejected the operation")
		}
		return message{}, errors.New(r.GetMessage())
	}
	if r.GetMessage() == "" {
		return tr("操作已完成", "Operation complete"), nil
	}
	return literal(r.GetMessage()), nil
}

func onOff(value string) (bool, error) {
	switch value {
	case "on":
		return true, nil
	case "off":
		return false, nil
	default:
		return false, tr("请输入 on 或 off", "Enter on or off")
	}
}

type inventory struct {
	device   string
	services []*pb.ForwardServerDTO
}
type actionResult struct {
	message        message
	detail         []message
	remote         *inventory
	permissions    *permissionInventory
	account        *account.Status
	accountChecked bool
	refresh        bool
}

func execute(ctx context.Context, host *localCore, c *control, name string, args []string) (actionResult, error) {
	result := actionResult{message: tr("操作已完成", "Operation complete"), refresh: true}
	switch name {
	case "init":
		_, err := desktopinit.Create(host.dir, args[0])
		result.message = tr("设备身份已创建，可以启动核心", "Device identity created. You can start the core now")
		return result, err
	case "start", "stop", "restart":
		var err error
		if name == "start" || name == "restart" {
			id, identityErr := readIdentity(host.dir)
			if identityErr != nil {
				return result, identityErr
			}
			if !id.serve {
				result.account, result.accountChecked, err = host.checkAccount(ctx, false)
				if err != nil {
					return result, err
				}
			}
		}
		if name != "start" {
			if name == "stop" && !host.owned() {
				return result, tr("此核心的生命周期由启动它的程序管理", "This core is managed by the program that started it")
			}
			shutdown, cancel := context.WithTimeout(ctx, 5*time.Second)
			err = host.stop(shutdown)
			cancel()
			if err != nil {
				return result, err
			}
		}
		if name != "stop" {
			err = host.start(ctx)
		}
		return result, err
	case "activate", "account":
		client, err := account.DefaultClient()
		if err != nil {
			return result, err
		}
		if name == "activate" {
			result.account, err = client.Activate(ctx, host.dir, args[0])
		} else {
			result.account, err = client.Check(ctx, host.dir)
		}
		result.message = tr("官网账号和设备绑定已验证", "Account and device binding verified")
		return result, err
	}
	if c == nil {
		return result, tr("请先启动或连接本机核心", "Start or connect to the local core first")
	}
	timeout := rpcTimeout
	switch name {
	case "connect", "reconnect", "link", "tun":
		timeout = 90 * time.Second
	case "lighthouse":
		timeout = 22 * time.Second
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	peer := func() *pb.GetInfoByNameRequest { return &pb.GetInfoByNameRequest{Name: args[0]} }
	set := func(r *pb.BaseResponse, err error) (actionResult, error) {
		result.message, err = checked(r, err)
		return result, err
	}
	switch name {
	case "connect":
		target, expected := args[0], strings.ToLower(args[1])
		if validKey(target) {
			target = strings.ToLower(target)
		} else if !validEndpoint(target) {
			return result, tr("请输入有效设备公钥或 host:port 地址", "Enter a valid device public key or host:port address")
		}
		if expected != "" {
			if !validKey(expected) || !validEndpoint(target) {
				return result, tr("固定公钥校验仅用于地址连接", "Public key pinning requires connecting by address")
			}
			view, err := c.GetViewInfo(ctx, &pb.NullRequest{})
			if err != nil {
				return result, err
			}
			if !view.GetSupportsPinnedAddressFallback() {
				return result, tr("当前核心不支持地址公钥固定校验，请升级核心", "Update the core to verify a pinned public key when connecting by address")
			}
		}
		return set(c.Connect(ctx, &pb.ConnectRequest{Target: target, ExpectedPeerKey: expected}))
	case "reconnect":
		return set(c.ReconnectInfoByName(ctx, peer()))
	case "disconnect":
		return set(c.DisconnectInfoByName(ctx, peer()))
	case "remove":
		return set(c.RemoveInfoByName(ctx, peer()))
	case "tun":
		return set(c.StartTunMode(ctx, peer()))
	case "link":
		return set(c.JettyConnect(ctx, &pb.JettyConnectRequest{From: args[0], Target: args[1]}))
	case "trust", "untrust":
		return set(c.TrustPeer(ctx, &pb.TrustPeerRequest{PublicKey: strings.ToLower(args[0]), Label: arg(args, 1), Remove: name == "untrust"}))
	case "permissions":
		key := strings.ToLower(args[0])
		r, err := c.GetPeerPermissions(ctx, &pb.GetPeerPermissionsRequest{PublicKey: key})
		if err != nil {
			return result, err
		}
		result.permissions = &permissionInventory{key: key, grants: r.GetGrants()}
		result.message = tr("已读取设备权限", "Peer permissions loaded")
		result.refresh = false
		return result, nil
	case "grant", "revoke":
		request, err := permissionRequest(args, name == "revoke")
		if err != nil {
			return result, err
		}
		return set(c.SetPeerPermission(ctx, request))
	case "block", "pause", "unblock":
		return set(c.SetPeerBlock(ctx, &pb.SetPeerBlockRequest{PublicKey: strings.ToLower(args[0]), Label: arg(args, 1), Remove: name == "unblock", Temporary: name == "pause"}))
	case "forward":
		return set(c.SetNewForward(ctx, &pb.SetNewForwardRequest{IP: args[1], Proto: strings.ToLower(args[0]), Notice: args[2], Ports: strings.Split(args[3], "|")}))
	case "unpublish":
		return set(c.DeleteForward(ctx, &pb.DeleteForwardServerRequest{ForwardName: []string{args[0]}}))
	case "open":
		address, ok := JettyNat.ForwardListenAddress(args[2])
		if !ok {
			return result, tr("请输入本机 IP 地址和端口（1–65535），IPv6 地址请用方括号括起", "Enter a local IP and port (1–65535). Enclose IPv6 addresses in brackets")
		}
		return set(c.OpenForward(ctx, &pb.OpenForwardRequest{TargetName: args[0], ForwardName: args[1], ListenAddr: address}))
	case "close-forward":
		return set(c.StopOnForwardServer(ctx, &pb.StopOnForwardServerRequest{InfoName: args[0], ForwardName: args[1]}))
	case "remote":
		r, err := c.GetInfoForwards(ctx, peer())
		if err != nil {
			return result, err
		}
		if !r.GetSuccess() {
			return result, tr("无法读取远端服务", "Could not read remote services")
		}
		result.remote = &inventory{args[0], r.GetList()}
		result.message = tr("发现 %d 个远端服务", "Found %d remote services", len(r.GetList()))
		return result, nil
	case "peer":
		err := inspectPeer(ctx, c, peer(), &result)
		return result, err
	case "peers":
		v, err := c.GetInfoConnections(ctx, peer())
		if err != nil {
			return result, err
		}
		if !v.GetSuccess() {
			return result, tr("无法查询相邻节点", "Could not list neighboring nodes")
		}
		result.detail = []message{tr("相邻节点 %d", "Neighboring nodes: %d", len(v.GetList()))}
		for _, node := range v.GetList() {
			result.detail = append(result.detail, literal(node))
		}
		return result, nil
	case "ipv6":
		enabled, err := onOff(args[0])
		if err != nil {
			return result, err
		}
		return set(c.SetDiscoveryPreferences(ctx, &pb.DiscoveryPreferences{PreferIPv6: enabled}))
	case "rename", "tun-mode", "lighthouse":
		r, err := c.GetCoreConfig(ctx, &pb.GetCoreConfigRequest{})
		cfg := r.GetData()
		if err != nil {
			return result, err
		}
		if cfg == nil {
			return result, tr("无法读取核心配置", "Could not read the core configuration")
		}
		switch name {
		case "rename":
			cfg.Name = args[0]
		case "tun-mode":
			cfg.TunOn, err = onOff(args[0])
			if err != nil {
				return result, err
			}
		case "lighthouse":
			return result, connectLighthouse(ctx, c, cfg, account.Lighthouse{Name: args[2], Address: args[0], PublicKey: strings.ToLower(args[1])})
		}
		return set(c.UpdateConfig(ctx, &pb.UpdateConfigRequest{Data: cfg}))
	}
	return result, tr("未知操作", "Unknown operation")
}

func inspectPeer(ctx context.Context, c *control, peer *pb.GetInfoByNameRequest, result *actionResult) error {
	r, err := c.GetInfoByName(ctx, peer)
	if err != nil {
		return err
	}
	d := r.GetData()
	if d == nil {
		return tr("设备不存在", "Device not found")
	}
	result.detail = peerDetails(d)
	traffic, err := c.GetPeerTraffic(ctx, &pb.PeerTrafficRequest{PublicKey: d.GetPublicKey()})
	if err != nil {
		result.detail = append(result.detail, tr("累计流量 · %s", "Total traffic · %s", rpcMessage(err)))
		return nil
	}
	result.detail = append(result.detail,
		tr("累计发送  %s", "Total sent  %s", formatBytes(traffic.GetBytesSent())),
		tr("累计接收  %s", "Total received  %s", formatBytes(traffic.GetBytesReceived())),
		tr("丢包估算  %.2f%%", "Estimated packet loss  %.2f%%", traffic.GetLossRate()*100))
	return nil
}

func applyPreference(current preferences, name string, args []string) (preferences, bool, error) {
	next := current
	switch name {
	case "favorite", "hide-history":
		key := strings.ToLower(args[0])
		if !validKey(key) {
			return current, true, tr("需要 64 位设备公钥", "A 64-character device public key is required")
		}
		if name == "favorite" {
			next.Favorites = maps.Clone(current.Favorites)
			if next.Favorites[key] {
				delete(next.Favorites, key)
			} else {
				next.Favorites[key] = true
			}
		} else {
			next.HiddenHistory = maps.Clone(current.HiddenHistory)
			next.HiddenHistory[key] = true
		}
	case "restore-history":
		next.HiddenHistory = make(map[string]bool)
	case "overview-reset":
		next.Cards = slices.Clone(overviewCards)
		next.HiddenCards = make(map[string]bool)
		next.CardSizes = make(map[string]cardSize)
		next.Layout = "auto"
	case "overview":
		idx := slices.Index(next.Cards, args[0])
		if idx < 0 {
			return current, true, tr("未知总览卡片", "Unknown overview card")
		}
		if args[1] == "toggle" {
			next.HiddenCards = maps.Clone(current.HiddenCards)
			next.HiddenCards[args[0]] = !next.HiddenCards[args[0]]
		} else {
			offset := 1
			if args[1] == "up" {
				offset = -1
			} else if args[1] != "down" {
				return current, true, tr("请输入 up、down 或 toggle", "Enter up, down or toggle")
			}
			other := idx + offset
			if other >= 0 && other < len(next.Cards) {
				next.Cards = slices.Clone(current.Cards)
				next.Cards[idx], next.Cards[other] = next.Cards[other], next.Cards[idx]
			}
		}
	case "card-size":
		if !slices.Contains(current.Cards, args[0]) {
			return current, true, tr("未知总览卡片", "Unknown overview card")
		}
		if !slices.Contains([]string{"half", "wide", "full"}, args[1]) || !slices.Contains([]string{"auto", "compact", "normal", "tall"}, args[2]) {
			return current, true, tr("请输入有效的卡片宽度和高度", "Enter a valid card width and height")
		}
		next.CardSizes = maps.Clone(current.CardSizes)
		next.CardSizes[args[0]] = cardSize{args[1], args[2]}
	case "layout":
		if !slices.Contains([]string{"auto", "stack", "grid"}, args[0]) {
			return current, true, tr("请输入 auto、stack 或 grid", "Enter auto, stack or grid")
		}
		next.Layout = args[0]
	case "theme":
		if args[0] != "dark" && args[0] != "light" {
			return current, true, tr("请输入 dark 或 light", "Enter dark or light")
		}
		next.Theme = args[0]
	case "language":
		selected := language(arg(args, 0))
		if !selected.supported() {
			return current, true, tr("请输入 zh-CN 或 en", "Enter zh-CN or en")
		}
		next.Language = selected
	case "autostart", "discovery":
		v, err := onOff(args[0])
		if err != nil {
			return current, true, err
		}
		if name == "autostart" {
			next.AutoStart = v
		} else {
			next.Discovery = &v
		}
	default:
		return current, false, nil
	}
	return next, true, nil
}

func permissionRequest(args []string, remove bool) (*pb.SetPeerPermissionRequest, error) {
	if len(args) < 2 {
		return nil, tr("缺少公钥或权限能力", "A public key and capability are required")
	}
	request := &pb.SetPeerPermissionRequest{
		PublicKey:  strings.ToLower(args[0]),
		Capability: strings.ToLower(args[1]),
		Remove:     remove,
	}
	if request.Capability == JettyNat.CapabilityTunJoin || request.Capability == JettyNat.CapabilityPublishedForward {
		if arg(args, 2) != "" || arg(args, 3) != "" || arg(args, 4) != "" {
			return nil, tr("此权限不接受地址、协议或端口范围", "This capability does not take an address, protocol or port range")
		}
		return request, nil
	}
	if request.Capability != JettyNat.CapabilityForwardListen && request.Capability != JettyNat.CapabilityForwardDial {
		return nil, tr("未知的功能权限", "Unknown capability")
	}
	network, protocol, ports := arg(args, 2), strings.ToLower(arg(args, 3)), arg(args, 4)
	if network == "" || (protocol != "tcp" && protocol != "udp" && protocol != "any") {
		return nil, tr("转发权限需要地址范围及 tcp、udp 或 any 协议", "Forward permissions require an address range and tcp, udp or any protocol")
	}
	start, end, found := strings.Cut(ports, "-")
	if !found {
		end = start
	}
	startPort, err := strconv.ParseUint(start, 10, 16)
	if err != nil || startPort == 0 {
		return nil, tr("起始端口必须在 1–65535 范围内", "The starting port must be between 1 and 65535")
	}
	endPort, err := strconv.ParseUint(end, 10, 16)
	if err != nil || endPort < startPort {
		return nil, tr("端口范围无效", "Invalid port range")
	}
	request.Network = network
	request.Protocol = protocol
	request.PortStart = uint32(startPort)
	request.PortEnd = uint32(endPort)
	return request, nil
}

func arg(args []string, i int) string {
	if i < len(args) {
		return args[i]
	}
	return ""
}
