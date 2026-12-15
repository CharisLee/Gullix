import 'dart:io';

import 'package:flutter/material.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/controller.dart';

_DesktopLifecycle? _lifecycle;
Future<void> initializeDesktop(AppController controller) async {
  if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
  await windowManager.ensureInitialized();
  final executable = Platform.resolvedExecutable;
  final startupExecutable = Platform.isWindows
      ? '"${File(executable).parent.path}\\gullix_startup.exe"'
      : executable;
  launchAtStartup.setup(appName: 'Gullix', appPath: startupExecutable);
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      size: Size(1280, 860),
      minimumSize: Size(960, 700),
      center: true,
      title: 'Gullix',
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: false,
      backgroundColor: Color(0xFFF6F8FC),
    ),
    () async {
      await windowManager.show();
      await windowManager.focus();
    },
  );
  _lifecycle = _DesktopLifecycle(controller);
  windowManager.addListener(_lifecycle!);
  trayManager.addListener(_lifecycle!);
  await windowManager.setPreventClose(true);
  try {
    await trayManager.setIcon(
      Platform.isWindows
          ? 'assets/branding/gullix.ico'
          : 'assets/branding/gullix.png',
    );
    await trayManager.setToolTip('Gullix · 连接你的每一处');
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'show', label: '打开 Gullix'),
          MenuItem.separator(),
          MenuItem(key: 'exit', label: '退出 Gullix'),
        ],
      ),
    );
    _lifecycle!.trayReady = true;
  } catch (_) {
    controller.addActivity('托盘图标初始化失败，关闭窗口时将退出程序', error: true);
  }
}

class _DesktopLifecycle with WindowListener, TrayListener {
  _DesktopLifecycle(this.controller);
  final AppController controller;
  bool trayReady = false, quitting = false;
  @override
  void onWindowClose() async {
    if (controller.closeToTray && trayReady) {
      await windowManager.hide();
    } else {
      await quit();
    }
  }

  Future<void> quit() async {
    if (quitting) return;
    quitting = true;
    // Hide immediately and wait for the owned core to clean up out of sight.
    try {
      await windowManager.hide();
    } catch (_) {}
    try {
      await trayManager.destroy();
    } catch (_) {}
    try {
      await controller.shutdown();
    } catch (_) {}
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  void onTrayIconMouseDown() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() async {
    await trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'exit') {
      await quit();
    } else {
      await windowManager.show();
      await windowManager.focus();
    }
  }
}

Future<void> setStartup(bool value) async {
  if (value) {
    await launchAtStartup.enable();
  } else {
    await launchAtStartup.disable();
  }
  if (await launchAtStartup.isEnabled() != value) {
    throw StateError('无法更新系统自启动设置');
  }
}

Future<void> minimizeWindow() => windowManager.minimize();
Future<void> maximizeWindow() async {
  if (await windowManager.isMaximized()) {
    await windowManager.unmaximize();
  } else {
    await windowManager.maximize();
  }
}

Future<void> closeWindow() => windowManager.close();

Future<void> revealWindowForApproval() async {
  if (_lifecycle == null || _lifecycle!.quitting) return;
  try {
    if (await windowManager.isMinimized()) await windowManager.restore();
    if (!await windowManager.isVisible()) await windowManager.show();
  } on Exception catch (error) {
    debugPrint('Gullix: $error');
  }
}

Future<void> openDataDirectory(String path) async {
  if (await Directory(path).exists()) {
    final command = Platform.isWindows
        ? 'explorer.exe'
        : Platform.isMacOS
        ? 'open'
        : 'xdg-open';
    await Process.start(command, [path], runInShell: false);
  }
}

Future<void> openWebAddress(String address) async {
  await launchUrl(Uri.parse(address), mode: LaunchMode.externalApplication);
}

Future<void> startWindowDrag() => windowManager.startDragging();
