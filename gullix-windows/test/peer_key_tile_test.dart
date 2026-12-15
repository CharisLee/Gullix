import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gullix_desktop/ui/app.dart';

void main() {
  for (final width in [320.0, 360.0, 412.0, 800.0]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets(
        'peer key keeps both ends visible at $width dp and $scale scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 900);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          var copied = false;
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 900),
                  textScaler: TextScaler.linear(scale),
                ),
                child: AlertDialog(
                  content: SizedBox(
                    width: 550,
                    height: 300,
                    child: ListView(
                      children: [
                        PeerKeyTile(
                          name: '很长的同账号设备名称 · Long device name',
                          publicKey:
                              'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123123456',
                          actions: [
                            IconButton(
                              onPressed: () {},
                              icon: const Icon(Icons.visibility_outlined),
                            ),
                            IconButton(
                              onPressed: () => copied = true,
                              icon: const Icon(Icons.copy),
                            ),
                            const Text(
                              '同账号 · 自动白名单',
                              style: TextStyle(fontSize: 11),
                            ),
                            IconButton(
                              onPressed: () {},
                              icon: const Icon(
                                Icons.admin_panel_settings_outlined,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          final preview = find.textContaining(RegExp(r'^ab.*….*56$'));
          expect(preview, findsOneWidget);
          expect(tester.widget<Text>(preview).maxLines, 1);
          final copy = find.byIcon(Icons.copy);
          if (width < 480 || scale > 1) {
            expect(
              tester.getTopLeft(copy).dy,
              greaterThan(tester.getBottomLeft(preview).dy),
            );
          } else {
            expect(
              tester.getTopLeft(copy).dx,
              greaterThan(tester.getTopRight(preview).dx),
            );
          }
          await tester.tap(copy);
          expect(copied, isTrue);
        },
      );
    }
  }
}
