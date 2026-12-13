import 'dart:io';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'app.dart';
import 'core/app_controller.dart';
import 'core/theme/bbbl_theme.dart';
import 'widgets/apple_emoji.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppleEmojiRegistry.init();
  await AppleEmojiRegistry.loadEmojiFont();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      size: Size(1160, 740),
      minimumSize: Size(880, 600),
      center: true,
      backgroundColor: BbblColors.bg,
      title: 'BBBL',
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.setPreventClose(true);
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final controller = AppController();
  runApp(BbblApp(controller: controller));
  await controller.initialize();
}
