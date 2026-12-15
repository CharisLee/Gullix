import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/controller.dart';
import '../core/release.dart';
import '../core/models.dart';
import 'desktop.dart';
part 'pages.dart';
part 'dialogs.dart';
part 'network_map.dart';
part 'connection_approval.dart';
part 'peer_permissions.dart';
part 'update_check.dart';

const blue = Color(0xFF3778EE), green = Color(0xFF23A77C);

class GullixShell extends StatefulWidget {
  const GullixShell({
    super.key,
    required this.controller,
    required this.loadRelease,
  });
  final AppController controller;
  final Future<ReleaseInfo> Function() loadRelease;
  @override
  State<GullixShell> createState() => _GullixShellState();
}

class _GullixShellState extends State<GullixShell> {
  AppController get c => widget.controller;
  int page = 0, serviceTab = 0;
  String historyQuery = '';
  bool historyStarredOnly = false;
  String query = '', deviceFilter = '全部';
  final search = TextEditingController();
  bool get mobile => !kIsWeb && Platform.isAndroid;
  bool get backgroundCore => mobile && !c.gateway.demo && c.gateway.ownsProcess;
  bool get macOS => !kIsWeb && Platform.isMacOS;
  bool get windows => !kIsWeb && Platform.isWindows;
  bool get dark => Theme.of(context).brightness == Brightness.dark;
  Color get ink => dark ? const Color(0xFFE7EDF8) : const Color(0xFF202B42);
  bool _showingConnectionRequest = false;
  Future<ReleaseInfo>? _releaseCheck;
  ReleaseInfo? _pendingUpdate;
  bool _showingUpdate = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_scheduleConnectionRequest);
    _scheduleConnectionRequest();
    if (!kIsWeb && !c.gateway.demo) unawaited(_checkForUpdatesAtStartup());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == true) _scheduleUpdateDialog();
  }

  @override
  void didUpdateWidget(covariant GullixShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == c) return;
    oldWidget.controller.removeListener(_scheduleConnectionRequest);
    c.addListener(_scheduleConnectionRequest);
    _scheduleConnectionRequest();
  }

  void _scheduleConnectionRequest() {
    if (_showingConnectionRequest || c.nextConnectionRequest == null) return;
    _showingConnectionRequest = true;
    unawaited(_handleConnectionRequest());
  }

  Future<void> _handleConnectionRequest() async {
    try {
      await revealWindowForApproval();
      if (!mounted) return;
      final request = c.nextConnectionRequest;
      if (request != null) await showConnectionRequest(request);
    } finally {
      _showingConnectionRequest = false;
      if (mounted) {
        _scheduleConnectionRequest();
        _scheduleUpdateDialog();
      }
    }
  }

  @override
  void dispose() {
    c.removeListener(_scheduleConnectionRequest);
    search.dispose();
    super.dispose();
  }

  void update(VoidCallback action) => setState(action);
  void navigate(int value) {
    setState(() {
      page = value;
      query = '';
      search.clear();
    });
  }

  void toast(String text, {bool error = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (error) messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, style: const TextStyle(color: Colors.white)),
        backgroundColor: error
            ? const Color(0xFFB54A4A)
            : const Color(0xFF273650),
        behavior: SnackBarBehavior.floating,
        width: mobile ? null : 460,
        duration: Duration(seconds: error ? 7 : 4),
      ),
    );
  }

  Future<void> perform(
    Future<void> Function() action, {
    String? success,
  }) async {
    success ??= c.tr('操作已完成', 'Done');
    final failure = await c.run(action, success: success);
    toast(
      failure ??
          (c.gateway.demo ? c.tr('演示：$success', 'Demo: $success') : success),
      error: failure != null,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, child) {
      final width = MediaQuery.sizeOf(context).width;
      return Scaffold(
        bottomNavigationBar: mobile ? mobileNavigation() : null,
        body: SafeArea(
          child: Row(
            children: [
              if (!mobile) sidebar(width < 1020),
              Expanded(
                child: Column(
                  children: [
                    if (mobile) mobileTopbar() else topbar(),
                    if (c.gateway.demo) demoBanner(),
                    if (c.busy) const LinearProgressIndicator(minHeight: 2),
                    Expanded(
                      child: c.loading
                          ? const Center(child: CircularProgressIndicator())
                          : AnimatedSwitcher(
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.topLeft,
                                fit: StackFit.expand,
                                children: [...previous, ?current],
                              ),
                              duration: const Duration(milliseconds: 180),
                              child: SingleChildScrollView(
                                key: ValueKey(page),
                                padding: EdgeInsets.all(
                                  mobile ? 14 : (width < 1050 ? 22 : 32),
                                ),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 1400,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      pageHeading(),
                                      const SizedBox(height: 24),
                                      if (!c.connected && page != 3)
                                        offlineCard(),
                                      if (page == 0) overview(),
                                      if (page == 1) devicesPage(),
                                      if (page == 2) servicesPage(),
                                      if (page == 3) settingsPage(),
                                      const SizedBox(height: 18),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget mobileTopbar() => AppBar(
    title: const Text('Gullix'),
    primary: false,
    actions: [
      IconButton(
        tooltip: c.tr('活动与诊断', 'Activity and diagnostics'),
        onPressed: showActivity,
        icon: const Icon(Icons.notifications_none_rounded),
      ),
    ],
  );

  Widget mobileNavigation() => NavigationBar(
    selectedIndex: page,
    onDestinationSelected: navigate,
    destinations: [
      NavigationDestination(
        icon: const Icon(Icons.space_dashboard_outlined),
        label: c.tr('总览', 'Overview'),
      ),
      NavigationDestination(
        icon: const Icon(Icons.devices_outlined),
        label: c.tr('设备', 'Devices'),
      ),
      NavigationDestination(
        icon: const Icon(Icons.grid_view_outlined),
        label: c.tr('服务', 'Services'),
      ),
      NavigationDestination(
        icon: const Icon(Icons.tune_outlined),
        label: c.tr('设置', 'Settings'),
      ),
    ],
  );

  Widget sidebar(bool narrow) {
    final labels = [
      c.tr('总览', 'Overview'),
      c.tr('设备', 'Devices'),
      c.tr('服务', 'Services'),
      c.tr('设置', 'Settings'),
    ];
    final icons = [
      Icons.space_dashboard_outlined,
      Icons.devices_rounded,
      Icons.grid_view_rounded,
      Icons.tune_rounded,
    ];
    return Container(
      width: narrow ? 88 : 228,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          right: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 24),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 25),
            child: Row(
              children: [
                Image.asset(
                  'assets/branding/gullix.png',
                  width: 44,
                  height: 44,
                ),
                if (!narrow) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Gullix',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.8,
                          ),
                        ),
                        Text(
                          c.tr('连接，自由发生', 'Connect your devices'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(height: narrow ? 39 : 43),
          if (!narrow)
            Padding(
              padding: const EdgeInsets.fromLTRB(29, 0, 0, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  c.tr('我的空间', 'Workspace'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          for (var i = 0; i < 4; i++)
            Padding(
              padding: EdgeInsets.fromLTRB(
                narrow ? 14 : 16,
                3,
                narrow ? 14 : 16,
                3,
              ),
              child: Tooltip(
                message: labels[i],
                child: Material(
                  color: page == i
                      ? (dark
                            ? blue.withValues(alpha: .18)
                            : const Color(0xFFEDF3FF))
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => navigate(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 15,
                        horizontal: 14,
                      ),
                      child: Row(
                        mainAxisAlignment: narrow
                            ? MainAxisAlignment.center
                            : MainAxisAlignment.start,
                        children: [
                          Icon(
                            icons[i],
                            size: 21,
                            color: page == i ? blue : const Color(0xFF8C97AA),
                          ),
                          if (!narrow) ...[
                            const SizedBox(width: 14),
                            Text(
                              labels[i],
                              style: TextStyle(
                                color: page == i ? blue : ink,
                                fontWeight: page == i
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            if (i == 1) ...[
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: dark
                                      ? const Color(0xFF343E51)
                                      : const Color(0xFFE9EDF4),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '${c.snapshot.devices.length}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          const Spacer(),
          if (!narrow)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xFF222A36)
                      : const Color(0xFFF6F8FC),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.hub_outlined, size: 17, color: blue),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            c.tr('点对点，自由连接', 'Peer-to-peer networking'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      c.tr(
                        '让你的设备与服务，\n跨越网络，彼此可达。',
                        'Reach your devices and services across networks.',
                      ),
                      style: TextStyle(fontSize: 11, height: 1.8),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () => openWebAddress('https://2t2t.top'),
                      child: Text(
                        c.tr('了解 Gullix  ↗', 'About Gullix ↗'),
                        style: TextStyle(
                          color: blue,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 22),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 26),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: dark
                        ? const Color(0xFF30394A)
                        : const Color(0xFFF0F3F8),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(
                    Icons.window_rounded,
                    size: 16,
                    color: Color(0xFF7B8CA9),
                  ),
                ),
                if (!narrow) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.tr('Windows 客户端', 'Windows client'),
                          style: TextStyle(fontSize: 11, color: ink),
                        ),
                        Text(
                          c.tr(
                            'v$gullixVersion · 开源社区版',
                            'v$gullixVersion · Community edition',
                          ),
                          style: TextStyle(
                            fontSize: 10,
                            color: Color(0xFF94A0B4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 22),
        ],
      ),
    );
  }

  Widget topbar() => GestureDetector(
    onPanStart: kIsWeb ? null : (_) => startWindowDrag(),
    child: Container(
      height: 62,
      padding: const EdgeInsets.only(left: 32, right: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Row(
        children: [
          Text(
            c.tr('我的空间', 'Workspace'),
            style: TextStyle(fontSize: 12, color: Color(0xFF9CA6B8)),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Icon(
              Icons.chevron_right,
              size: 15,
              color: Color(0xFFB6BECC),
            ),
          ),
          Text(
            [
              c.tr('总览', 'Overview'),
              c.tr('设备', 'Devices'),
              c.tr('服务', 'Services'),
              c.tr('设置', 'Settings'),
            ][page],
            style: TextStyle(
              fontSize: 12,
              color: ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          statusPill(
            c.connected
                ? c.tr('本地核心已连接', 'Local core connected')
                : c.tr('本地核心未连接', 'Local core disconnected'),
            c.connected ? green : const Color(0xFF9AA5B5),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: c.connected && c.snapshot.bestLighthouse != null
                ? c.tr(
                    '${c.snapshot.bestLighthouse!.name} · ${c.snapshot.bestLighthouse!.latencyMs} ms · 已验证身份和发现服务',
                    '${c.snapshot.bestLighthouse!.name} · ${c.snapshot.bestLighthouse!.latencyMs} ms · Discovery verified',
                  )
                : c.tr(
                    '灯塔帮助公钥发现；同一局域网的地址直连仍可独立使用',
                    'Lighthouses discover public keys. LAN addresses can still connect directly.',
                  ),
            child: statusPill(
              c.lighthouseLabel,
              c.connected && c.snapshot.bestLighthouse != null
                  ? green
                  : const Color(0xFF9AA5B5),
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            tooltip: c.tr('切换明暗主题', 'Toggle theme'),
            onPressed: () => c.setTheme(dark ? 'light' : 'dark'),
            icon: Icon(
              dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              size: 19,
            ),
          ),
          IconButton(
            tooltip: c.tr('活动与诊断', 'Activity and diagnostics'),
            onPressed: showActivity,
            icon: const Icon(Icons.notifications_none_rounded, size: 21),
          ),
          if (!kIsWeb) ...[
            const SizedBox(width: 8),
            IconButton(
              tooltip: c.tr('最小化', 'Minimize'),
              onPressed: minimizeWindow,
              icon: const Icon(Icons.remove, size: 17),
            ),
            IconButton(
              tooltip: c.tr('最大化 / 还原', 'Maximize / restore'),
              onPressed: maximizeWindow,
              icon: const Icon(Icons.crop_square, size: 15),
            ),
            IconButton(
              tooltip: c.tr('关闭窗口', 'Close window'),
              onPressed: closeWindow,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ],
      ),
    ),
  );
  Widget demoBanner() => Container(
    width: double.infinity,
    color: dark ? const Color(0xFF423A24) : const Color(0xFFFFF7DD),
    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 9),
    child: Row(
      children: [
        Icon(Icons.science_outlined, size: 16, color: Color(0xFFAE8424)),
        SizedBox(width: 9),
        Expanded(
          child: Text(
            c.tr(
              '交互演示模式 · 设备、连接和流量均为示例数据，操作仅在此预览中生效。',
              'Demo mode · Devices, connections, and traffic are simulated.',
            ),
            style: TextStyle(fontSize: 11, color: Color(0xFF9B7627)),
          ),
        ),
      ],
    ),
  );
  Widget pageHeading() => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                c.tr('连接你的每一处', 'Connect your devices'),
                c.tr('你的设备，始终在一起', 'Your devices'),
                c.tr('让服务跨越网络', 'Services across networks'),
                c.tr('让 Gullix 更合你意', 'Gullix settings'),
              ][page],
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
                color: ink,
                letterSpacing: -.6,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              [
                c.tr(
                  '在这里，照看你的设备、服务与每一次连接。',
                  'Manage your devices, services, and connections.',
                ),
                c.tr(
                  '安全连接你的电脑、NAS 与硬件节点。',
                  'Connect securely to computers, NAS, and other nodes.',
                ),
                c.tr(
                  '访问远端服务，或把本地服务分享给信任的设备。',
                  'Access remote services or share local services with trusted devices.',
                ),
                c.tr(
                  mobile ? '管理这台设备的身份、外观与组网。' : '管理这台电脑的身份、外观与运行方式。',
                  mobile
                      ? 'Manage this device, appearance, and networking.'
                      : 'Manage this device, appearance, and startup behavior.',
                ),
              ][page],
              style: const TextStyle(fontSize: 12, color: Color(0xFF8995AA)),
            ),
          ],
        ),
      ),
      if (page < 2)
        FilledButton.icon(
          onPressed: c.busy || !c.connected ? null : addDevice,
          icon: const Icon(Icons.add, size: 18),
          label: Text(c.tr('添加设备', 'Add device')),
        ),
      if (page == 2 && !mobile)
        FilledButton.icon(
          onPressed: c.busy || !c.connected
              ? null
              : () => serviceTab == 1 ? publishService() : accessService(),
          icon: const Icon(Icons.add, size: 18),
          label: Text(
            serviceTab == 1
                ? c.tr('发布本地服务', 'Publish local service')
                : c.tr('访问远端服务', 'Access remote service'),
          ),
        ),
    ],
  );
  Widget statusPill(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    ),
  );
  Widget panel({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(23),
  }) => Card(
    child: Padding(padding: padding, child: child),
  );
  Widget sectionTitle(String title, {String? action, VoidCallback? onTap}) =>
      Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onTap,
              child: Text(action, style: const TextStyle(fontSize: 11)),
            ),
        ],
      );
  Widget offlineCard() => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: panel(
      child: Row(
        children: [
          Icon(
            mobile && c.error == null
                ? Icons.power_settings_new_rounded
                : Icons.wifi_off_rounded,
            color: mobile && c.error == null
                ? const Color(0xFF8995AA)
                : const Color(0xFFD7A03B),
            size: 28,
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  backgroundCore
                      ? c.tr('正在连接后台核心', 'Connecting to the background core')
                      : c.gateway.initialized
                      ? (c.gateway.activated
                            ? (mobile
                                  ? c.tr('等待启动核心', 'Ready to start')
                                  : c.tr('核心尚未连接', 'Core disconnected'))
                            : c.tr(
                                mobile ? '导入官网 Key，激活这台设备' : '导入官网 Key，激活这台电脑',
                                'Import a portal key to activate this device',
                              ))
                      : c.tr(
                          mobile ? '欢迎使用 Gullix' : '欢迎，把这台电脑加入你的空间',
                          'Welcome to Gullix',
                        ),
                  style: TextStyle(color: ink, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 7),
                Text(
                  c.gateway.initialized
                      ? (c.error ??
                            (backgroundCore
                                ? c.tr(
                                    '可等待自动恢复，或停止核心。',
                                    'Wait for recovery or stop the core.',
                                  )
                                : c.tr(
                                    '启动本地核心后即可连接设备',
                                    'Start the local core to connect devices',
                                  )))
                      : c.tr(
                          mobile
                              ? '为这台 Android 设备创建身份后即可继续。'
                              : '先为这台电脑创建独立身份，或选择已有的数据目录。',
                          'Create a device identity or select an existing data directory.',
                        ),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          FilledButton(
            onPressed: c.busy
                ? null
                : backgroundCore
                ? confirmStop
                : () => c.gateway.initialized
                      ? (c.gateway.activated
                            ? perform(
                                c.gateway.start,
                                success: c.tr('核心已启动', 'Core started'),
                              )
                            : activateDevice())
                      : onboarding(),
            child: Text(
              backgroundCore
                  ? c.tr('停止核心', 'Stop core')
                  : c.gateway.initialized
                  ? (c.gateway.activated
                        ? c.tr('启动核心', 'Start core')
                        : c.tr('导入激活 Key', 'Import activation key'))
                  : c.tr('开始使用', 'Get started'),
            ),
          ),
          if (!mobile && !c.gateway.initialized) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => perform(
                c.gateway.chooseExisting,
                success: c.tr('已选择已有身份', 'Existing identity selected'),
              ),
              child: Text(c.tr('使用已有身份', 'Use existing identity')),
            ),
          ],
        ],
      ),
    ),
  );
}
