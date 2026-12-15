import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gullix_desktop/core/gateway_native.dart';
import 'package:gullix_desktop/core/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const runtime = MethodChannel('top.gullix/runtime');
  const events = EventChannel('top.gullix/coreEvents');
  late NativeGateway gateway;
  late MockStreamHandlerEventSink sink;
  late String state;
  final calls = <String>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('gullix-service-');
    final config = await File(
      '${root.path}/config/core.ini',
    ).create(recursive: true);
    addTearDown(() async {
      await config.delete();
      await config.parent.delete();
      await root.delete();
    });
    state = 'stopped';
    calls.clear();
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, stream) => sink = stream),
    );
    messenger.setMockMethodCallHandler(runtime, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'coreState':
          return state;
        case 'startCore':
          expect(call.arguments, {'dataDirectory': root.path});
          state = 'running';
          return true;
        case 'stopCore':
          state = 'stopped';
          return null;
        default:
          fail('Unexpected service call ${call.method}');
      }
    });
    gateway = NativeGateway(
      directoryOverride: root.path,
      androidRuntimeOverride: runtime,
      requireActivation: false,
      enableLighthouses: false,
    );
    addTearDown(gateway.dispose);
    await gateway.discover();
  });

  test('polling waits for recovery and explicit stop cancels it', () async {
    await expectLater(gateway.refresh(), throwsA(isA<CoreIdle>()));
    expect(gateway.ownsProcess, isFalse);
    state = 'starting';
    await expectLater(gateway.refresh(), throwsA(isA<CoreIdle>()));
    expect(gateway.ownsProcess, isTrue);
    await gateway.stop();
    expect(gateway.ownsProcess, isFalse);
    expect(calls, ['coreState', 'coreState', 'stopCore']);
  });

  test(
    'a failed UI attachment never restarts or tears down a live service',
    () async {
      // An empty config deliberately fails local attachment before opening a socket.
      await expectLater(gateway.start(), throwsStateError);
      expect(gateway.ownsProcess, isTrue);
      await expectLater(gateway.start(), throwsStateError);
      await expectLater(gateway.refresh(), throwsStateError);
      await gateway.dispose();
      expect(state, 'running');
      expect(calls.where((call) => call != 'coreState'), ['startCore']);
    },
  );

  test('service forwards diagnostics, network changes and exits', () async {
    final received = gateway.events.take(3).toList();
    sink.success('unstructured process output');
    sink.success('GULLIX_DIAGNOSTIC core.go:123');
    sink.success('GULLIX_NETWORK');
    sink.success('GULLIX_EXIT 137');
    final result = await received.timeout(const Duration(seconds: 2));
    expect(result.first.diagnosticSource, 'core.go:123');
    expect(result[1].networkChanged, isTrue);
    expect(result.last.unexpectedExit, isTrue);
    expect(result.last.message, contains('137'));
  });
}
