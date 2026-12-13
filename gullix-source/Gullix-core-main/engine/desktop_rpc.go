package engine

import (
	"context"
	"core/core_grpc"
	JettyNat "core/jetty_nat"
	"core/tun"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"
)

func (s *CoreGrpcServer) GetMyForwardServers(context.Context, *core_grpc.NullRequest) (*core_grpc.GetInfoForwardsResponse, error) {
	list := s.coreMgr.GetMyForwardServers()
	out := &core_grpc.GetInfoForwardsResponse{Success: true}
	for _, v := range list {
		out.List = append(out.List, v.DTO())
	}
	return out, nil
}
func (s *CoreGrpcServer) OpenForward(ctx context.Context, r *core_grpc.OpenForwardRequest) (*core_grpc.BaseResponse, error) {
	listenAddr, ok := JettyNat.ForwardListenAddress(r.GetListenAddr())
	if !ok {
		return nil, status.Error(codes.InvalidArgument, "请输入本机 IP 地址和端口（1–65535），IPv6 地址请用方括号括起")
	}
	info, ok := s.coreMgr.GetByName(r.TargetName)
	if !ok {
		return nil, status.Error(codes.NotFound, "设备不存在")
	}
	success, err := info.SendOpenForwardName(r.ForwardName, listenAddr)
	if err != nil {
		return nil, status.Error(codes.FailedPrecondition, err.Error())
	}
	return &core_grpc.BaseResponse{Success: success}, nil
}
func (s *CoreGrpcServer) TrustPeer(ctx context.Context, r *core_grpc.TrustPeerRequest) (*core_grpc.BaseResponse, error) {
	if err := s.coreMgr.GetConfig().TrustPeer(r.PublicKey, r.Label, r.Remove); err != nil {
		return nil, status.Error(codes.InvalidArgument, err.Error())
	}
	return &core_grpc.BaseResponse{Success: true}, nil
}

func (s *CoreGrpcServer) GetPeerPermissions(_ context.Context, r *core_grpc.GetPeerPermissionsRequest) (*core_grpc.GetPeerPermissionsResponse, error) {
	permission, publishedForward, known := s.coreMgr.GetConfig().PeerPermissionSnapshot(r.GetPublicKey())
	if !known {
		return nil, status.Error(codes.NotFound, "设备不在信任列表或同账号设备列表中")
	}
	response := &core_grpc.GetPeerPermissionsResponse{}
	if permission.TunJoin {
		response.Grants = append(response.Grants, &core_grpc.PeerPermissionGrant{Capability: JettyNat.CapabilityTunJoin})
	}
	if publishedForward {
		response.Grants = append(response.Grants, &core_grpc.PeerPermissionGrant{Capability: JettyNat.CapabilityPublishedForward})
	}
	for _, rule := range permission.ForwardListen {
		response.Grants = append(response.Grants, permissionGrantDTO(JettyNat.CapabilityForwardListen, rule))
	}
	for _, rule := range permission.ForwardDial {
		response.Grants = append(response.Grants, permissionGrantDTO(JettyNat.CapabilityForwardDial, rule))
	}
	return response, nil
}

func permissionGrantDTO(capability string, rule JettyNat.ForwardPermissionRule) *core_grpc.PeerPermissionGrant {
	return &core_grpc.PeerPermissionGrant{
		Capability: capability, Network: rule.Network, Protocol: rule.Protocol,
		PortStart: uint32(rule.PortStart), PortEnd: uint32(rule.PortEnd),
	}
}

func (s *CoreGrpcServer) SetPeerPermission(_ context.Context, r *core_grpc.SetPeerPermissionRequest) (*core_grpc.BaseResponse, error) {
	if r == nil || r.PortStart > 65535 || r.PortEnd > 65535 {
		return nil, status.Error(codes.InvalidArgument, "权限请求参数无效")
	}
	rule := JettyNat.ForwardPermissionRule{
		Network: r.Network, Protocol: r.Protocol,
		PortStart: uint16(r.PortStart), PortEnd: uint16(r.PortEnd),
	}
	cfg := s.coreMgr.GetConfig()
	if err := cfg.SetPeerPermission(r.PublicKey, r.Capability, rule, r.Remove); err != nil {
		return nil, status.Error(codes.InvalidArgument, err.Error())
	}
	cfg.EnforcePeerPermissions(r.PublicKey)
	return &core_grpc.BaseResponse{Success: true}, nil
}
func (s *CoreGrpcServer) UpdateConfig(ctx context.Context, r *core_grpc.UpdateConfigRequest) (*core_grpc.BaseResponse, error) {
	if r.Data == nil {
		return nil, status.Error(codes.InvalidArgument, "缺少配置")
	}
	// Permit only the display name and the explicit TUN consent switch.
	current := s.coreMgr.GetConfig().DTO()
	candidate := proto.Clone(r.Data).(*core_grpc.AppConfigDTO)
	candidateName := candidate.Name
	candidate.Name = current.Name
	candidate.TunOn = current.TunOn
	defer func() { candidate.Name = candidateName }()
	if !proto.Equal(candidate, current) {
		return nil, status.Error(codes.InvalidArgument, "仅支持修改设备名称和 TUN 组网开关；其他字段不可修改")
	}
	if r.Data.TunOn && (!current.TunOn || !tun.Ready()) {
		if err := tun.CheckPermission(ctx); err != nil {
			return nil, status.Error(codes.FailedPrecondition, err.Error())
		}
	}
	on := r.Data.TunOn
	savedName := candidateName
	if savedName == current.Name {
		savedName = ""
	} // Preserve a rename awaiting restart.
	if err := JettyNat.SaveDesktopSettings(savedName, &on); err != nil {
		return nil, status.Error(codes.InvalidArgument, err.Error())
	}
	if on != current.TunOn || on {
		s.coreMgr.ApplyTunEnabled(on)
	}
	return &core_grpc.BaseResponse{Success: true, Message: "TUN 开关已生效；名称修改在重启核心后生效"}, nil
}
