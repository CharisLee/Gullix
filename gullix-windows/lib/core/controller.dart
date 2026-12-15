import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grpc/grpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diagnostics.dart';
import 'models.dart';

class Activity {
  Activity(this.message, {this.error = false}) : time = DateTime.now();
  final String message;
  final bool error;
  final DateTime time;
}

enum OverviewWidth {
  half(0.5),
  wide(0.75),
  full(1);

  const OverviewWidth(this.fraction);
  final double fraction;
}

enum OverviewRatio {
  automatic(null),
  panoramic(2),
  landscape(1.5),
  square(1),
  portrait(0.8);

  const OverviewRatio(this.ratio);
  final double? ratio;
}

typedef OverviewSize = ({OverviewWidth width, OverviewRatio ratio});

class AppController extends ChangeNotifier {
  AppController(this.gateway, {this.diagnostics});
  final CoreGateway gateway;
  final ErrorDiagnostics? diagnostics;
  bool get errorReporting => diagnostics?.enabled ?? false;

  Future<void> setErrorReporting(bool value) async {
    final saved = diagnostics?.setEnabled(value);
    notifyListeners();
    await saved;
  }

  CoreSnapshot snapshot = const CoreSnapshot();
  bool loading = true, connected = false, busy = false;
  String get lighthouseLabel => !connected
      ? '灯塔 · 等待核心'
      : snapshot.bestLighthouse != null
      ? '灯塔 · 发现可用'
      : snapshot.lighthouses.any((l) => l.state == 'connecting')
      ? '灯塔 · 连接中'
      : '灯塔 · 暂不可用';
  String? error;
  double up = 0, down = 0;
  final List<double> history = List.filled(45, 0, growable: true);
  final List<Activity> activities = [];
  final Set<String> favorites = {};
  String theme = 'light', language = 'zh';
  bool get english => language == 'en';
  List<PeerHistory> _connections = const [];
  static const overviewCards = [
    'core',
    'summary',
    'history',
    'devices',
    'traffic',
    'services',
    'activity',
  ];
  List<String> _overviewOrder = overviewCards;
  List<String> get overviewOrder => List.unmodifiable(_overviewOrder);
  static const OverviewSize defaultOverviewSize = (
    width: OverviewWidth.half,
    ratio: OverviewRatio.automatic,
  );
  final Map<String, OverviewSize> _overviewSizes = {};
  OverviewSize overviewSize(String id) =>
      _overviewSizes[id] ?? defaultOverviewSize;
  final Map<String, ConnectionRequest> _connectionRequests = {};
  final Map<String, Timer> _requestExpiry = {};
  ConnectionRequest? get nextConnectionRequest =>
      _connectionRequests.values.firstOrNull;
  bool hasConnectionRequest(String id) => _connectionRequests.containsKey(id);

  void _removeConnectionRequest(String id) {
    _connectionRequests.remove(id);
    _requestExpiry.remove(id)?.cancel();
  }

  void _resetConnectionRequests() {
    for (final timer in _requestExpiry.values) {
      timer.cancel();
    }
    _requestExpiry.clear();
    _connectionRequests.clear();
  }

  Future<void> respondToConnection(
    ConnectionRequest request,
    ConnectionChoice choice,
  ) async {
    if (!hasConnectionRequest(request.id) ||
        !request.expiresAt.isAfter(DateTime.now())) {
      return;
    }
    switch (choice) {
      case ConnectionChoice.pause:
      case ConnectionChoice.block:
        await gateway.setPeerBlock(
          request.publicKey,
          request.name,
          temporary: choice == ConnectionChoice.pause,
        );
      case ConnectionChoice.accept:
      case ConnectionChoice.trust:
      case ConnectionChoice.decline:
        await gateway.respondToConnection(
          request.id,
          allow: choice != ConnectionChoice.decline,
          trust: choice == ConnectionChoice.trust,
        );
    }
    _removeConnectionRequest(request.id);
    if (!_disposed) notifyListeners();
  }

  String _historyPreference(String kind, String peer) =>
      'history.$kind.${snapshot.publicKey}.$peer';

  bool isHistoryStarred(PeerHistory peer) =>
      _prefs?.getBool(_historyPreference('starred', peer.key)) ?? false;

  List<PeerHistory> get connections => _connections.where((peer) {
    final deleted = _prefs?.getInt(_historyPreference('deleted', peer.key));
    return deleted == null || peer.connectedAt.microsecondsSinceEpoch > deleted;
  }).toList();

  Future<void> toggleHistoryStar(PeerHistory peer) async {
    await _prefs?.setBool(
      _historyPreference('starred', peer.key),
      !isHistoryStarred(peer),
    );
    if (!_disposed) notifyListeners();
  }

  Future<void> deleteHistory(PeerHistory peer) async {
    final deletedKey = _historyPreference('deleted', peer.key);
    final starKey = _historyPreference('starred', peer.key);
    await _prefs?.setInt(deletedKey, peer.connectedAt.microsecondsSinceEpoch);
    await _prefs?.remove(starKey);
    if (!_disposed) notifyListeners();
  }

  Future<void> setOverviewLayout(
    Iterable<String> order,
    Map<String, OverviewSize> sizes,
  ) async {
    _overviewSizes
      ..clear()
      ..addEntries(
        sizes.entries.where((entry) => overviewCards.contains(entry.key)),
      );
    _overviewOrder = {
      ...order.where(overviewCards.contains),
      ...overviewCards,
    }.toList();
    notifyListeners();
    await _prefs?.setStringList('overviewOrder', _overviewOrder);
    await _prefs?.setStringList('overviewSizes', [
      for (final entry in _overviewSizes.entries)
        '${entry.key}:${entry.value.width.name}:${entry.value.ratio.name}',
    ]);
  }

  String tr(String chinese, String english) => this.english ? english : chinese;
  Future<void> setLanguage(String value) async {
    language = value == 'en' ? 'en' : 'zh';
    notifyListeners();
    await _prefs?.setString('language', language);
  }

  bool closeToTray = true, autoStart = false;
  bool startCoreOnLaunch = false;
  bool get canStartCoreOnLaunch =>
      !gateway.demo && gateway.initialized && gateway.activated;
  SharedPreferences? _prefs;
  Timer? _poll;
  StreamSubscription<CoreEvent>? _subscription;
  bool _disposed = false, _refreshing = false;
  Future<void> initialize() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      theme = _prefs!.getString('theme') ?? 'light';
      language = _prefs!.getString('language') == 'en' ? 'en' : 'zh';
      closeToTray = _prefs!.getBool('closeToTray') ?? true;
      autoStart = _prefs!.getBool('autoStart') ?? false;
      startCoreOnLaunch = _prefs!.getBool('startCoreOnLaunch') ?? false;
      _overviewOrder = {
        ...(_prefs!.getStringList('overviewOrder') ?? []).where(
          overviewCards.contains,
        ),
        ...overviewCards,
      }.toList();
      for (final value
          in _prefs!.getStringList('overviewSizes') ?? const <String>[]) {
        final parts = value.split(':');
        if (parts.length != 3 || !overviewCards.contains(parts[0])) continue;
        final width = OverviewWidth.values
            .where((option) => option.name == parts[1])
            .firstOrNull;
        final ratio = OverviewRatio.values
            .where((option) => option.name == parts[2])
            .firstOrNull;
        if (width != null && ratio != null) {
          _overviewSizes[parts[0]] = (width: width, ratio: ratio);
        }
      }
      favorites.addAll(_prefs!.getStringList('favorites') ?? []);
      await gateway.discover();
      if (_disposed) return;
      _updateDiagnosticIdentity();
      _subscription = gateway.events.listen((e) {
        if (_disposed) return;
        if (e.networkChanged) {
          unawaited(refresh());
          return;
        }
        if (e.approvalsReset) _resetConnectionRequests();
        if (e.closedRequestId case final id?) _removeConnectionRequest(id);
        if (e.request case final request?) {
          final remaining = request.expiresAt.difference(DateTime.now());
          if (remaining > Duration.zero) {
            _removeConnectionRequest(request.id);
            _connectionRequests[request.id] = request;
            _requestExpiry[request.id] = Timer(remaining, () {
              _removeConnectionRequest(request.id);
              if (!_disposed) notifyListeners();
            });
          }
        }
        if (e.up != null) {
          up = e.up!;
          down = e.down ?? 0;
          history.removeAt(0);
          history.add(down);
        }
        if (e.diagnosticSource case final source?) {
          diagnostics?.record(DiagnosticCode.coreError, source: source);
          return;
        }
        if (e.unexpectedExit) diagnostics?.record(DiagnosticCode.coreExit);
        if (e.message.isNotEmpty) addActivity(e.message, error: e.error);
        if (!_disposed) notifyListeners();
      });
      if (startCoreOnLaunch && canStartCoreOnLaunch) {
        final failure = await run(
          gateway.start,
          success: tr('已自动启动本地核心', 'Local core started automatically'),
        );
        if (!connected && failure != null) error = failure;
      } else {
        await refresh();
      }
      if (!_disposed) {
        _poll = Timer.periodic(const Duration(seconds: 4), (_) => refresh());
      }
    } catch (e, stack) {
      _updateDiagnosticIdentity();
      error = readableError(e);
      addActivity(error!, error: true);
      diagnostics?.record(DiagnosticCode.appStart, error: e, stack: stack);
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> refresh() async {
    if (_refreshing || busy || _disposed) return;
    unawaited(
      gateway.refreshAccountPeers().then((changed) {
        if (changed && !_disposed) notifyListeners();
      }),
    );
    _refreshing = true;
    try {
      final next = await gateway.refresh();
      if (next.publicKey != snapshot.publicKey) _connections = const [];
      snapshot = next;
      _updateDiagnosticIdentity();
      try {
        _connections = await gateway.connectionHistory(next);
      } on Exception {
        // Keep the last successful read while the history file is unavailable.
      }
      final was = connected;
      connected = true;
      error = null;
      if (!was) addActivity(gateway.demo ? '已进入交互演示，所有设备和流量均为示例' : '已连接本地核心');
    } on CoreIdle {
      connected = false;
      up = 0;
      down = 0;
      error = null;
    } catch (e, stack) {
      if (connected) {
        addActivity(
          tr('与本地核心的连接已断开', 'Lost connection to the local core'),
          error: true,
        );
        diagnostics?.record(
          DiagnosticCode.coreDisconnect,
          error: e,
          stack: stack,
        );
      }
      connected = false;
      up = 0;
      down = 0;
      error = localizedError(e);
    } finally {
      _refreshing = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _updateDiagnosticIdentity() {
    diagnostics?.setDeviceIdentity(
      publicKey: snapshot.publicKey.isNotEmpty
          ? snapshot.publicKey
          : gateway.diagnosticPublicKey,
      account: gateway.accountName,
    );
  }

  Future<String?> run(Future<void> Function() task, {String? success}) async {
    if (busy) return '另一个操作正在进行，请稍候';
    busy = true;
    notifyListeners();
    String? failure;
    try {
      await task();
      if (success != null) addActivity(success);
    } catch (e, stack) {
      failure = localizedError(e);
      addActivity(failure, error: true);
      if (!_disposed) notifyListeners();
      if (e is Error && e is! StateError ||
          e is CoreStartTimeout ||
          e is CoreCommunicationError ||
          e is TimeoutException ||
          e is GrpcError && e.code == StatusCode.internal ||
          e is AndroidVpnError &&
              e.failure == AndroidVpnFailure.serviceUnavailable) {
        diagnostics?.record(
          DiagnosticCode.operationFailure,
          error: e,
          stack: stack,
        );
      }
    } finally {
      busy = false;
      await refresh();
      if (!_disposed) notifyListeners();
    }
    return failure;
  }

  void addActivity(String text, {bool error = false}) {
    activities.insert(0, Activity(text, error: error));
    if (activities.length > 200) activities.removeLast();
  }

  void favorite(String key) {
    if (!favorites.add(key)) favorites.remove(key);
    _prefs?.setStringList('favorites', favorites.toList());
    notifyListeners();
  }

  Future<void> setTheme(String value) async {
    theme = value;
    notifyListeners();
    await _prefs?.setString('theme', value);
  }

  Future<void> setCloseToTray(bool value) async {
    closeToTray = value;
    notifyListeners();
    await _prefs?.setBool('closeToTray', value);
  }

  Future<void> setAutoStart(bool value) async {
    autoStart = value;
    notifyListeners();
    await _prefs?.setBool('autoStart', value);
  }

  Future<void> setStartCoreOnLaunch(bool value) async {
    if (value && !canStartCoreOnLaunch) return;
    startCoreOnLaunch = value;
    notifyListeners();
    await _prefs?.setBool('startCoreOnLaunch', value);
  }

  String localizedError(Object error) {
    if (error is GrpcError && error.code == StatusCode.unimplemented) {
      return tr('核心版本过旧，请更新到配套核心。', 'Update to the bundled Gullix core.');
    }
    if (error is CoreStartTimeout) {
      return tr(
        '核心未能及时启动，请查看活动日志后重试。',
        'The core took too long to start. Check the activity log and try again.',
      );
    }
    if (error is CoreCommunicationError) {
      return tr(
        '核心暂未响应，请稍候重试。',
        'The core is taking longer to respond. Try again shortly.',
      );
    }
    if (error is AndroidVpnError) {
      return switch (error.failure) {
        AndroidVpnFailure.permissionRequired => tr(
          'VPN 授权尚未完成。若系统没有显示弹窗，请在系统 VPN 设置中检查其他应用是否启用了「始终开启的 VPN」，然后重试。',
          'VPN permission was not granted. If no prompt appeared, check whether another app has Always-on VPN enabled in Android VPN settings, then try again.',
        ),
        AndroidVpnFailure.restricted => tr(
          '此 Android 用户或工作资料的管理策略限制了 VPN 配置。',
          'VPN configuration is restricted by the policy for this Android user or work profile.',
        ),
        AndroidVpnFailure.promptUnavailable => tr(
          'Android 无法打开 VPN 授权窗口。请打开系统 VPN 设置检查后重试。',
          'Android could not open the VPN permission prompt. Check Android VPN settings and try again.',
        ),
        AndroidVpnFailure.serviceUnavailable => tr(
          '暂时无法启动 Gullix VPN。请检查系统 VPN 设置后重试。',
          'Gullix VPN could not start. Check Android VPN settings and try again.',
        ),
      };
    }
    final detail = error.toString();
    if (detail.contains('macOS TUN authorization cancelled')) {
      return tr(
        '已取消 macOS 组网授权，TUN 未开启。可再次打开开关重试。',
        'macOS authorization was canceled. TUN remains off; turn it on again to retry.',
      );
    }
    if (detail.contains('macOS TUN authorization timed out')) {
      return tr(
        'macOS 组网授权超时，请重试并在系统弹窗中确认。',
        'macOS authorization timed out. Retry and complete the system prompt.',
      );
    }
    if (detail.contains('macOS TUN helper')) {
      return tr(
        'macOS 无法启动或连接组网辅助程序，请重启 Gullix 后重新授权。',
        'macOS could not start or reach the networking helper. Restart Gullix and try again.',
      );
    }
    return readableError(error);
  }

  static String readableError(Object e) {
    final s = e is GrpcError ? e.message?.trim() ?? '' : e.toString();
    if (s.contains('未授权的公钥') || s.contains('设备尚未授权')) {
      final key = RegExp(r'未授权的公钥代号 ([a-f0-9]{64})').firstMatch(s)?.group(1);
      final side = s.contains('(remote)') ? '对方设备拒绝连接' : '设备授权未完成';
      return '$side：${key == null ? "双方尚未互相信任" : "公钥 $key 未被接收方信任"}。请在双方设备分别添加对方的完整设备公钥，选择“仅授权，等待对方”，完成后重试。已保存的本机授权会保留；灯塔不能替设备授权。';
    }
    if (s.contains('目标设备已被屏蔽')) {
      return '目标设备已被屏蔽，请在设置中管理黑名单。';
    }
    if (s == '接入被拒绝' || s.contains('Application error 0x193 (remote)')) {
      return '接入未获同意。请确认对方是否拒绝、屏蔽或超时。';
    }
    if (s.contains('开启 TUN 组网需要管理员权限')) {
      return switch (defaultTargetPlatform) {
        TargetPlatform.windows => '开启 TUN 需要以管理员身份运行 Gullix，并使用对应架构的 Wintun。',
        TargetPlatform.macOS =>
          '当前核心没有 macOS 组网授权，请先更新或重启 Gullix，再通过系统弹窗授权。macOS 不需要 Wintun。',
        _ => '开启 TUN 需要使用具备虚拟网卡和路由配置权限的核心。',
      };
    }
    if (e is GrpcError) {
      if (e.code == StatusCode.unauthenticated) {
        return '本地身份验证失败，请检查当前数据目录与通信密钥';
      }
      // The gRPC client sets details to an empty list for server replies
      // without extra details and leaves it null for local transport errors.
      if (e.details == null) {
        if (e.code == StatusCode.deadlineExceeded) {
          return '等待本地核心返回结果超时。';
        }
        if (e.code == StatusCode.unavailable) {
          return '核心尚未启动或暂时不可用，可尝试启动核心';
        }
      }
    } else if (s.contains('SocketException')) {
      return '核心尚未启动或暂时不可用，可尝试启动核心';
    }
    if (s.isEmpty) return '本地核心通信失败';
    return s.replaceFirst(RegExp(r'^(Exception|Bad state|StateError): '), '');
  }

  Future<void> shutdown() async {
    if (_disposed) return;
    _disposed = true;
    _poll?.cancel();
    _resetConnectionRequests();
    await _subscription?.cancel();
    await gateway.dispose();
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }
}
