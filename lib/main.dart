import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'app.dart';
import 'core/app_controller.dart';
import 'core/theme/bbbl_theme.dart';
import 'widgets/apple_emoji.dart';

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    PaintingBinding.instance.imageCache.maximumSize = 200;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      return true;
    };

    try {
      await AppleEmojiRegistry.init();
      await AppleEmojiRegistry.loadEmojiFont();
    } catch (_) {}

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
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
      } catch (_) {}
    }

    final controller = AppController();
    runApp(BbblApp(controller: controller));
    try {
      await controller.initialize();
    } catch (_) {}
  }, (Object error, StackTrace stack) {
    // Prevent unhandled async errors from terminating the Windows desktop process.
  });
}
