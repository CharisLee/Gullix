import 'dart:async';

class Device {
  const Device({
    required this.name,
    required this.key,
    required this.address,
    required this.status,
    this.tun = '',
    this.services = 0,
    this.since = '',
    this.delay = '',
    this.relayKey = '',
    this.accountPeer = false,
  });
  final String name, key, address, status, tun, since, delay, relayKey;
  final int services;
  final bool accountPeer;
  Device withAccountName(String accountName) => Device(
    name: accountName,
    key: key,
    address: address,
    status: status,
    tun: tun,
    services: services,
    since: since,
    delay: delay,
    relayKey: relayKey,
    accountPeer: true,
  );
  bool get online =>
      status.toLowerCase() == 'connected' ||
      status == '已连接' ||
      status == 'connect' ||
      status.toLowerCase() == 'online';
}

class PublishedService {
  const PublishedService(this.name, this.address, this.protocol, this.note);
  final String name, address, protocol, note;
}

typedef PeerPermission = ({
  String capability,
  String network,
  String protocol,
  int portStart,
  int portEnd,
});

const tunPeerPermission = (
  capability: 'tun.join',
  network: '',
  protocol: '',
  portStart: 0,
  portEnd: 0,
);

const publishedForwardPeerPermission = (
  capability: 'forward.published',
  network: '',
  protocol: '',
  portStart: 0,
  portEnd: 0,
);

class ActiveService {
  const ActiveService(
    this.name,
    this.device,
    this.local,
    this.remote,
    this.protocol,
    this.hosting, {
    this.deviceKey = '',
  });
  final String name, device, local, remote, protocol, deviceKey;
  final bool hosting;
}

class LighthouseStatus {
  const LighthouseStatus({
    required this.name,
    required this.address,
    required this.publicKey,
    this.state = 'waiting',
    this.latencyMs,
    this.checkedAt,
    this.stabilityScore,
    this.successRate,
    this.selected = false,
    this.managedRelay = false,
    this.community = false,
  });
  final String name, address, publicKey, state;
  final int? latencyMs;
  final DateTime? checkedAt;
  final double? stabilityScore, successRate;
  final bool selected, managedRelay, community;
  bool get available => state == 'available';
  bool get validEndpoint {
    final endpoint = Uri.tryParse('udp://$address');
    return name.trim().isNotEmpty &&
        !name.contains(RegExp(r'[|=\r\n\x00]')) &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(publicKey) &&
        address.length <= 260 &&
        !address.contains(RegExp(r'[\s/\\@?#\x00-\x1f]')) &&
        endpoint != null &&
        endpoint.host.isNotEmpty &&
        endpoint.hasPort &&
        endpoint.port >= 1 &&
        endpoint.port <= 65535;
  }

  String get label => switch (state) {
    'available' => '发现服务可用',
    'connecting' => '正在连接',
    'unreachable' => '连接失败，将自动重试',
    'unresponsive' => '连接存在，发现服务未响应',
    _ => '等待核心启动',
  };
}

class CoreSnapshot {
  const CoreSnapshot({
    this.name = '我的电脑',
    this.publicKey = '',
    this.devices = const [],
    this.published = const [],
    this.active = const [],
    this.trusted = const {},
    this.lighthouses = const [],
    this.tunEnabled = false,
    this.preferIPv6 = false,
    this.networkSummary = '',
  });
  final String name, publicKey;
  final bool tunEnabled, preferIPv6;
  final String networkSummary;
  final List<Device> devices;
  final List<PublishedService> published;
  final List<ActiveService> active;
  final Map<String, String> trusted;
  Map<String, String> get trustedDevices => Map.fromEntries(
    trusted.entries.where((e) => !e.value.startsWith('@lighthouse:')),
  );
  final List<LighthouseStatus> lighthouses;
  LighthouseStatus? get bestLighthouse {
    final available = lighthouses.where((v) => v.available).toList()
      ..sort((a, b) {
        if (a.selected != b.selected) return a.selected ? -1 : 1;
        return (a.stabilityScore ?? a.latencyMs?.toDouble() ?? 99999).compareTo(
          b.stabilityScore ?? b.latencyMs?.toDouble() ?? 99999,
        );
      });
    return available.isEmpty ? null : available.first;
  }
}

class PeerHistory {
  const PeerHistory(this.key, this.name, this.connectedAt);
  final String key, name;
  final DateTime connectedAt;
}

class NatObservation {
  const NatObservation(
    this.state,
    this.mapping,
    this.filtering,
    this.checkedAt,
  );
  final String state, mapping, filtering;
  final DateTime? checkedAt;
}

class NetworkTopology {
  const NetworkTopology(
    this.peers,
    this.relays,
    this.partial, {
    this.nat = const {},
  });
  final Map<String, NatObservation> nat;
  final Map<String, List<String>> peers;
  final Map<String, Map<String, String>> relays;
  final bool partial;
}

class ConnectionRequest {
  const ConnectionRequest(
    this.id,
    this.publicKey,
    this.name,
    this.address,
    this.expiresAt,
  );
  final String id, publicKey, name, address;
  final DateTime expiresAt;
}

enum ConnectionChoice { accept, trust, decline, pause, block }

class PeerTraffic {
  const PeerTraffic(this.sent, this.received, this.lossRate);
  final int sent, received;
  final double lossRate;
}

class CoreIdle implements Exception {
  const CoreIdle();
}

class CoreStartTimeout implements Exception {
  const CoreStartTimeout();
}

class CoreCommunicationError implements Exception {
  const CoreCommunicationError();
}

enum AndroidVpnFailure {
  permissionRequired,
  restricted,
  promptUnavailable,
  serviceUnavailable,
}

class AndroidVpnError implements Exception {
  const AndroidVpnError(this.failure);

  final AndroidVpnFailure failure;
}

class CoreEvent {
  const CoreEvent(
    this.message, {
    this.error = false,
    this.diagnosticSource,
    this.unexpectedExit = false,
    this.networkChanged = false,
    this.up,
    this.down,
    this.request,
    this.closedRequestId,
    this.approvalsReset = false,
  });
  final ConnectionRequest? request;
  final String? closedRequestId;
  final bool approvalsReset;
  final String message;
  final bool error;
  final String? diagnosticSource;
  final bool unexpectedExit;
  final bool networkChanged;
  final double? up, down;
}

abstract class CoreGateway {
  bool get demo;
  bool get initialized;
  bool get activated;
  String get accountName;
  String get diagnosticPublicKey;
  Map<String, String> get accountPeers;
  Future<bool> refreshAccountPeers();
  Future<void> activate(String key);
  bool get ownsProcess;
  String get dataDirectory;
  bool get usesCustomLighthouse;
  LighthouseStatus? get customLighthouse;
  Future<void> configureLighthouse({
    required bool useCustom,
    LighthouseStatus? custom,
  });
  Stream<CoreEvent> get events;
  Future<void> discover();
  Future<CoreSnapshot> refresh();
  Future<String?> coreVersion();
  Future<void> createIdentity(String name);
  Future<void> chooseExisting();
  Future<void> start();
  Future<void> stop();
  Future<void> restart();
  Future<void> connectAddress(String address, {String? expectedKey});
  Future<void> connectKey(String key);
  Future<void> trust(String key, String label, {bool remove = false});
  Future<List<PeerPermission>> peerPermissions(String key);
  Future<void> setPeerPermission(
    String key,
    PeerPermission permission, {
    bool remove = false,
  });
  Future<void> respondToConnection(
    String id, {
    required bool allow,
    bool trust = false,
  });
  Future<Map<String, String>> blacklist();
  Future<void> setPeerBlock(
    String key,
    String label, {
    bool remove = false,
    bool temporary = false,
  });
  Future<PeerTraffic?> peerTraffic(String key);
  Future<void> deviceAction(String name, String action);
  Future<List<PublishedService>> remoteServices(String name);
  Future<void> publish(String ip, String protocol, String port, String note);
  Future<void> deletePublished(String name);
  Future<void> openService(String device, String name, String address);
  Future<void> closeService(String device, String name);
  Future<void> saveName(String name);
  Future<void> setTunEnabled(bool enabled);
  Future<void> setPreferIPv6(bool enabled);
  Future<NetworkTopology> topology();
  Future<List<PeerHistory>> connectionHistory(CoreSnapshot snapshot);
  Future<void> dispose();
}

String formatRate(double value) {
  if (value >= 1024 * 1024) {
    return '${(value / 1024 / 1024).toStringAsFixed(1)} MB/s';
  }
  if (value >= 1024) return '${(value / 1024).toStringAsFixed(1)} KB/s';
  return '${value.toStringAsFixed(0)} B/s';
}
