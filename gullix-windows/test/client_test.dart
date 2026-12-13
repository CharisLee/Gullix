import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gullix_desktop/main.dart';
import 'package:gullix_desktop/core/controller.dart';
import 'package:gullix_desktop/core/gateway_demo.dart';
import 'package:gullix_desktop/core/models.dart';
import 'package:gullix_desktop/core/release.dart';

class UninitializedGateway extends DemoGateway {
  @override
  bool get demo => false;
  @override
  bool get initialized => false;
  @override
  bool get activated => false;
  @override
  String get accountName => '';
  @override
  Future<void> discover() async {}
  @override
  Future<CoreSnapshot> refresh() async => throw StateError('尚未创建本机身份');
}

class CoreVersionGateway extends UninitializedGateway {
  final version = Completer<String?>();

  @override
  Future<String?> coreVersion() => version.future;
}

class StartupGateway extends UninitializedGateway {
  StartupGateway({this.activated = true, this.startError});

  @override
  final bool activated;
  final StateError? startError;
  int starts = 0;
  bool running = false;

  @override
  bool get initialized => true;

  @override
  Future<void> start() async {
    starts++;
    if (startError case final error?) throw error;
    running = true;
  }

  @override
  Future<CoreSnapshot> refresh() async {
    if (!running) throw const CoreIdle();
    return const CoreSnapshot();
  }
}

class ApprovalDemoGateway extends DemoGateway {
  final incoming = StreamController<CoreEvent>();
  final answers = <String>[];

  @override
  Stream<CoreEvent> get events => incoming.stream;

  @override
  Future<void> respondToConnection(
    String id, {
    required bool allow,
    bool trust = false,
  }) async {
    answers.add('$id:$allow:$trust');
  }

  @override
  Future<void> setPeerBlock(
    String key,
    String label, {
    bool remove = false,
    bool temporary = false,
  }) async {
    answers.add('$key:$temporary');
    await super.setPeerBlock(key, label, remove: remove, temporary: temporary);
  }

  @override
  Future<void> dispose() async {
    await incoming.close();
    await super.dispose();
  }
}

class AccountPeersDemoGateway extends DemoGateway {
  @override
  Map<String, String> get accountPeers => {
    'a' * 64: '账号内的 NAS',
    'd' * 64: '本机',
    'e' * 64: '账号内的笔记本',
  };

  String? connectedKey;
  GrpcError? connectionError;

  @override
  Future<void> connectKey(String key) async {
    if (connectionError case final error?) throw error;
    connectedKey = key;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'startup update shows the release notes while the core is offline',
    (tester) async {
      final controller = AppController(UninitializedGateway());
      final check = Completer<ReleaseInfo>();
      var calls = 0;
      await controller.initialize();
      addTearDown(controller.shutdown);
      await tester.pumpWidget(
        GullixApp(
          controller: controller,
          loadRelease: () {
            calls++;
            return check.future;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(controller.connected, isFalse);
      expect(find.text('发现新版本'), findsNothing);

      check.complete(const ReleaseInfo('9999.1', notes: '修复设备发现\n新增组网设置'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.textContaining('9999.1'), findsOneWidget);
      expect(find.text('修复设备发现\n新增组网设置'), findsOneWidget);
      expect(find.text('官网下载'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本'), findsNothing);
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(controller.shutdown);
    },
  );

  for (final unavailable in [false, true]) {
    testWidgets(
      'startup stays quiet when ${unavailable ? 'offline' : 'current'}',
      (tester) async {
        final controller = AppController(UninitializedGateway());
        await controller.initialize();
        addTearDown(controller.shutdown);
        await tester.pumpWidget(
          GullixApp(
            controller: controller,
            loadRelease: () async {
              if (unavailable) throw const FormatException('Offline');
              return const ReleaseInfo(gullixVersion);
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(controller.shutdown);
      },
    );
  }

  test('core launch setting is applied on reopen for linked devices', () async {
    SharedPreferences.setMockInitialValues({'autoStart': true});
    final first = AppController(StartupGateway());
    addTearDown(first.shutdown);
    await first.initialize();
    expect(first.connected, isFalse);
    await first.setStartCoreOnLaunch(true);
    expect(first.connected, isFalse);

    final gateway = StartupGateway();
    final reopened = AppController(gateway);
    addTearDown(reopened.shutdown);
    await reopened.initialize();
    expect(reopened.startCoreOnLaunch, isTrue);
    expect(gateway.starts, 1);
    expect(reopened.connected, isTrue);

    final unlinked = StartupGateway(activated: false);
    final skipped = AppController(unlinked);
    addTearDown(skipped.shutdown);
    await skipped.initialize();
    expect(unlinked.starts, 0);
  });

  test('automatic startup failure is visible on launch', () async {
    SharedPreferences.setMockInitialValues({'startCoreOnLaunch': true});
    final gateway = StartupGateway(startError: StateError('Device revoked'));
    final controller = AppController(gateway);
    addTearDown(controller.shutdown);
    await controller.initialize();
    expect(gateway.starts, 1);
    expect(controller.connected, isFalse);
    expect(controller.error, contains('Device revoked'));
  });

  testWidgets('trusted device permissions can be granted and revoked', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = DemoGateway();
    final key = 'a' * 64;
    await gateway.trust(key, 'NAS');
    final controller = AppController(gateway);
    addTearDown(controller.shutdown);
    await controller.initialize();
    await tester.pumpWidget(GullixApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设备').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理信任').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设备权限'));
    await tester.pumpAndSettle();

    final tun = find.widgetWithText(SwitchListTile, '允许 TUN 组网');
    expect(tester.widget<SwitchListTile>(tun).value, isFalse);
    await tester.tap(tun);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tun).value, isTrue);

    await tester.tap(find.text('添加转发权限'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('转发类型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('连接本机侧的目标').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '::1/128');
    await tester.enterText(find.byType(TextFormField).at(1), '8000-8100');
    await tester.tap(find.text('授权'));
    await tester.pumpAndSettle();
    expect(find.text('::1/128 · TCP · 8000–8100'), findsOneWidget);
    expect((await gateway.peerPermissions(key)).length, 2);

    await tester.tap(find.byTooltip('撤销转发权限'));
    await tester.pumpAndSettle();
    await tester.tap(tun);
    await tester.pumpAndSettle();
    expect(await gateway.peerPermissions(key), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(controller.shutdown);
  });

  testWidgets('settings show the installed version with the core offline', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CoreVersionGateway();
    final controller = AppController(gateway);
    addTearDown(controller.shutdown);
    await controller.initialize();
    await tester.pumpWidget(GullixApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置').first);
    await tester.pumpAndSettle();

    expect(controller.connected, isFalse);
    expect(find.text('内核版本'), findsOneWidget);
    expect(find.text('正在读取…'), findsOneWidget);
    gateway.version.complete('v0.1.0-dev.34+g0123456');
    await tester.pumpAndSettle();
    expect(find.text('v0.1.0-dev.34+g0123456'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(controller.shutdown);
  });

  testWidgets('same-account devices appear once and connect by key', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = AccountPeersDemoGateway();
    final controller = AppController(gateway);
    addTearDown(controller.shutdown);
    await controller.initialize();
    await tester.pumpWidget(GullixApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设备').first);
    await tester.pumpAndSettle();
    expect(find.text('账号内的笔记本'), findsOneWidget);
    expect(find.text('账号内的 NAS'), findsOneWidget);
    expect(find.text('家里的 NAS'), findsNothing);
    expect(find.text('本机'), findsNothing);
    expect(find.text('同账号 · 自动白名单'), findsNWidgets(2));
    expect(find.text('未连接'), findsOneWidget);
    await tester.ensureVisible(find.widgetWithText(TextButton, '连接'));
    await tester.tap(find.widgetWithText(TextButton, '连接'));
    await tester.pumpAndSettle();
    expect(gateway.connectedKey, 'e' * 64);
    expect(controller.snapshot.trusted, isEmpty);

    await tester.tap(find.widgetWithText(TextButton, '设备详情').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('设备权限'));
    await tester.pumpAndSettle();
    final tun = find.widgetWithText(SwitchListTile, '允许 TUN 组网');
    final forwarding = find.widgetWithText(SwitchListTile, '允许已发布服务转发');
    expect(tester.widget<SwitchListTile>(tun).value, isTrue);
    expect(tester.widget<SwitchListTile>(forwarding).value, isTrue);
    await tester.tap(forwarding);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(forwarding).value, isFalse);
    expect(controller.snapshot.trusted, isEmpty);
    await tester.tap(find.text('关闭').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    final manageTrust = find.widgetWithText(TextButton, '管理信任');
    await tester.ensureVisible(manageTrust);
    await tester.tap(manageTrust);
    await tester.pumpAndSettle();
    final laptop = find.widgetWithText(ListTile, '账号内的笔记本');
    await tester.tap(
      find.descendant(of: laptop, matching: find.byTooltip('设备权限')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tun).value, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(controller.shutdown);
  });

  testWidgets('dark connection toasts show the specific core error in white', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = AccountPeersDemoGateway();
    final controller = AppController(gateway);
    addTearDown(controller.shutdown);
    await controller.initialize();
    await controller.setTheme('dark');
    await tester.pumpWidget(GullixApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设备').first);
    await tester.pumpAndSettle();

    final connect = find.widgetWithText(TextButton, '连接');
    await tester.ensureVisible(connect);
    for (final (code, message) in [
      (StatusCode.notFound, '未找到目标：已查询的灯塔中没有该设备'),
      (StatusCode.unavailable, '网络连接失败：无法连接目标地址'),
    ]) {
      gateway.connectionError = GrpcError.custom(code, message, const []);
      await tester.tap(connect);
      await tester.pumpAndSettle();
      final notice = tester.widget<Text>(find.text(message));
      expect(notice.style?.color, Colors.white);
      expect(controller.activities.first.message, message);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(controller.shutdown);
  });
  testWidgets(
    'overview settings persist a separate width and ratio for each card',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = AppController(DemoGateway());
      addTearDown(controller.shutdown);
      await controller.initialize();
      await tester.pumpWidget(GullixApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('调整卡片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview-width-core')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全宽').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview-ratio-core')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2:1').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(controller.overviewOrder, AppController.overviewCards);
      expect(controller.overviewSize('core'), (
        width: OverviewWidth.full,
        ratio: OverviewRatio.panoramic,
      ));
      expect(
        controller.overviewSize('history'),
        AppController.defaultOverviewSize,
      );
      final restored = AppController(DemoGateway());
      addTearDown(restored.shutdown);
      await restored.initialize();
      expect(restored.overviewSize('core'), controller.overviewSize('core'));
      await tester.runAsync(restored.shutdown);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(controller.shutdown);
    },
  );
  testWidgets(
    'settings language and connection requests work while another operation is pending',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = ApprovalDemoGateway();
      final controller = AppController(gateway);
      addTearDown(controller.shutdown);
      await controller.initialize();
      await tester.pumpWidget(GullixApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('设置').first);
      await tester.pumpAndSettle();
      expect(find.text('Language/语言'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Language/语言')).dy,
        greaterThan(tester.getBottomLeft(find.text('数据目录')).dy),
      );
      await tester.tap(find.text('简体中文'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(controller.language, 'en');

      final task = Completer<void>();
      final busy = controller.run(() => task.future);
      final key = '1' * 64;
      for (final button in [
        'Accept once',
        'Decline',
        'Decline for 5 min',
        'Block',
      ]) {
        gateway.incoming.add(
          CoreEvent(
            '',
            request: ConnectionRequest(
              button,
              key,
              'peer#panda',
              '127.0.0.1:5502',
              DateTime.now().add(const Duration(minutes: 1)),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Connection request'), findsOneWidget);
        expect(find.text(key), findsOneWidget);
        await tester.tap(
          find.widgetWithText(TextButton, button).evaluate().isNotEmpty
              ? find.widgetWithText(TextButton, button)
              : find.widgetWithText(FilledButton, button),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Connection request'), findsNothing);
      }
      expect(gateway.answers, [
        'Accept once:true:false',
        'Decline:false:false',
        '$key:true',
        '$key:false',
      ]);
      task.complete();
      await busy;
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(controller.shutdown);
    },
  );
  test('history deletions and stars are stored per identity', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(DemoGateway());
    await controller.initialize();
    final peer = controller.connections.first;
    await controller.toggleHistoryStar(peer);
    expect(controller.isHistoryStarred(peer), isTrue);
    await controller.deleteHistory(peer);
    expect(
      controller.connections.any((entry) => entry.key == peer.key),
      isFalse,
    );
    final restored = AppController(DemoGateway());
    await restored.initialize();
    expect(restored.isHistoryStarred(peer), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getInt(
        'history.deleted.${controller.snapshot.publicKey}.${peer.key}',
      ),
      isNotNull,
    );
    await controller.shutdown();
    await restored.shutdown();
  });
  test(
    'failed actions report failure and do not create a success event',
    () async {
      final c = AppController(DemoGateway());
      addTearDown(c.shutdown);
      await c.initialize();
      final error = await c.run(
        () async => throw StateError('连接被拒绝'),
        success: '不应出现',
      );
      expect(error, contains('连接被拒绝'));
      expect(c.activities.any((a) => a.message == '不应出现'), isFalse);
      expect(c.busy, isFalse);
      await c.shutdown();
    },
  );
  testWidgets(
    'uninitialized native client shows onboarding without demo devices',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(UninitializedGateway());
      addTearDown(c.shutdown);
      await c.initialize();
      await tester.pumpWidget(GullixApp(controller: c));
      await tester.pumpAndSettle();
      expect(find.text('开始使用'), findsOneWidget);
      expect(find.text('家里的 NAS'), findsNothing);
      expect(find.textContaining('交互演示模式'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(c.shutdown);
    },
  );
  testWidgets(
    'demo navigation, publishing validation and dark theme work at minimum window size',
    (tester) async {
      tester.view.physicalSize = const Size(960, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(DemoGateway());
      addTearDown(c.shutdown);
      await c.initialize();
      await tester.pumpWidget(GullixApp(controller: c));
      await tester.pumpAndSettle();
      expect(find.textContaining('交互演示模式'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('服务').first);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('我发布的服务').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('发布本地服务').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('发布服务'));
      await tester.pump();
      expect(find.text('端口范围为 1–65535'), findsOneWidget);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), '测试服务');
      await tester.enterText(fields.at(2), '8080');
      await tester.tap(find.text('发布服务'));
      await tester.pumpAndSettle();
      expect(find.text('测试服务'), findsOneWidget);
      await tester.tap(find.byTooltip('切换明暗主题'));
      await tester.pumpAndSettle();
      expect(c.theme, 'dark');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(c.shutdown);
    },
  );
  testWidgets('remote service mapping accepts wildcard and IPv6 listeners', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = DemoGateway();
    final controller = AppController(gateway);
    addTearDown(controller.shutdown);
    await controller.initialize();
    await tester.pumpWidget(GullixApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('服务').first);
    await tester.pumpAndSettle();

    for (final listen in ['0.0.0.0:15000', '[::]:15001']) {
      await tester.tap(find.text('访问远端服务').first);
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextFormField, '映射到本机地址');
      final submit = find.text('开始访问');
      await tester.enterText(field, '0.0.0.0:65536');
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('端口范围为 1–65535'), findsOneWidget);
      await tester.enterText(field, listen);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('映射到本机地址'), findsNothing);
      expect((await gateway.refresh()).active.last.local, listen);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(controller.shutdown);
  });
  testWidgets(
    'authorize-only saves trust and discovery settings support custom lighthouses',
    (tester) async {
      tester.view.physicalSize = const Size(960, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(DemoGateway());
      addTearDown(c.shutdown);
      await c.initialize();
      final count = c.snapshot.devices.length;
      await tester.pumpWidget(GullixApp(controller: c));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加设备').first);
      await tester.pumpAndSettle();
      final connectMode = find.byType(SegmentedButton<bool>);
      expect(tester.widget<SegmentedButton<bool>>(connectMode).selected, {
        false,
      });
      expect(
        tester.getTopLeft(find.text('通过公钥发现')).dx,
        lessThan(tester.getTopLeft(find.text('通过地址')).dx),
      );
      expect(find.text('对方地址'), findsNothing);
      await tester.tap(find.text('通过地址'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '对方地址'), findsOneWidget);
      expect(find.text('授权并连接'), findsOneWidget);
      await tester.tap(find.text('通过公钥发现'));
      await tester.pumpAndSettle();
      final publicKey = find.widgetWithText(TextFormField, '对方公钥');
      await tester.ensureVisible(publicKey);
      await tester.pumpAndSettle();
      await tester.enterText(publicKey, 'c' * 64);
      expect(
        tester.widget<TextFormField>(publicKey).controller!.text,
        'c' * 64,
      );
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('仅授权，等待对方'));
      await tester.tap(
        find.ancestor(
          of: find.text('仅授权，等待对方'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(c.snapshot.trusted.containsKey('c' * 64), isTrue);
      expect(c.snapshot.devices.length, count);
      expect(c.activities.any((a) => a.message.contains('已授权对方')), isTrue);
      await tester.tap(find.byTooltip('设置').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('选择灯塔'));
      await tester.tap(find.text('选择灯塔'));
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedButton<bool>), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(c.gateway.usesCustomLighthouse, isFalse);
      await tester.tap(find.text('自定义灯塔'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('lighthouse-address')),
        'my-lighthouse.example:5504',
      );
      await tester.enterText(
        find.byKey(const ValueKey('lighthouse-key')),
        'a' * 64,
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(c.gateway.usesCustomLighthouse, isTrue);
      expect(c.gateway.customLighthouse?.address, 'my-lighthouse.example:5504');
      await tester.tap(find.text('选择灯塔'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<bool>),
          matching: find.text('自动灯塔'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(c.gateway.usesCustomLighthouse, isFalse);
      expect(c.gateway.customLighthouse?.address, 'my-lighthouse.example:5504');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(c.shutdown);
    },
  );
  testWidgets('about groups support, community and license details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController(DemoGateway());
    addTearDown(c.shutdown);
    await c.initialize();
    await tester.pumpWidget(GullixApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置').first);
    await tester.pumpAndSettle();
    final about = find.text('关于我们');
    await tester.ensureVisible(about);
    expect(find.text('开源许可'), findsNothing);
    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(find.textContaining('X140J 和 Gullord'), findsOneWidget);
    expect(find.text('提交工单'), findsOneWidget);
    expect(find.text('用户社区'), findsOneWidget);
    expect(find.text('1095845545'), findsOneWidget);
    final license = find.text('开源许可');
    await tester.ensureVisible(license);
    await tester.tap(license);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('GNU Affero General Public License v3.0'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(c.shutdown);
  });
  testWidgets(
    'independent trust form and TUN consent are explicit and reversible',
    (tester) async {
      tester.view.physicalSize = const Size(960, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(DemoGateway());
      addTearDown(c.shutdown);
      await c.initialize();
      await tester.pumpWidget(GullixApp(controller: c));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('设备').first);
      await tester.pumpAndSettle();
      expect(find.text('通过公钥连接设备'), findsOneWidget);
      final count = c.snapshot.devices.length;
      await tester.tap(find.text('添加信任节点').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'GX1-invalid');
      await tester.tap(find.text('添加信任'));
      await tester.pumpAndSettle();
      expect(find.text('请输入完整的 64 位设备公钥'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, 'c' * 64);
      await tester.enterText(find.byType(TextFormField).at(1), 'panda 的笔记本');
      await tester.tap(find.text('添加信任'));
      await tester.pumpAndSettle();
      expect(c.snapshot.trusted['c' * 64], 'panda 的笔记本');
      expect(c.snapshot.devices.length, count);
      await tester.tap(find.byTooltip('设置').first);
      await tester.pumpAndSettle();
      final switchFinder = find.descendant(
        of: find
            .ancestor(of: find.text('TUN 模式组网'), matching: find.byType(Row))
            .first,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(switchFinder);
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(find.text('开启 TUN 模式组网？'), findsOneWidget);
      expect(c.snapshot.tunEnabled, isFalse);
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(c.snapshot.tunEnabled, isTrue);
      expect(c.snapshot.devices.every((d) => d.tun.isEmpty), isTrue);
      await tester.ensureVisible(switchFinder);
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(c.snapshot.tunEnabled, isFalse);
      expect(c.snapshot.devices.length, count);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(c.shutdown);
    },
  );
}
