import 'dart:io';
import 'package:flutter/material.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'core/app_controller.dart';
import 'core/theme/bbbl_theme.dart';
import 'features/chat/chat_panel.dart';
import 'features/presence/presence_sidebar.dart';
import 'features/schedules/schedules_drawer.dart';
import 'features/settings/settings_modal.dart';
import 'widgets/bbbl_toast.dart';
import 'widgets/close_action_dialog.dart';
import 'widgets/custom_title_bar.dart';
import 'widgets/tray_popover.dart';

/// Root BBBL MaterialApp with custom titlebar, OryvexVPN-style close modal & taskbar tray popover,
/// and Telegram Desktop-style smooth in/out notifications.
class BbblApp extends StatefulWidget {
  const BbblApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<BbblApp> createState() => _BbblAppState();
}

class _BbblAppState extends State<BbblApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onStateChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'BBBL',
      debugShowCheckedModeBanner: false,
      theme: BbblTheme.build(),
      home: _BbblHomeShell(
        controller: widget.controller,
        navigatorKey: _navKey,
      ),
    );
  }
}

class _BbblHomeShell extends StatefulWidget {
  const _BbblHomeShell({
    required this.controller,
    required this.navigatorKey,
  });

  final AppController controller;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<_BbblHomeShell> createState() => _BbblHomeShellState();
}

class _BbblHomeShellState extends State<_BbblHomeShell>
    with WindowListener, TrayListener {
  bool _trayPopoverMode = false;
  bool _closeDialogOpen = false;
  static const Size _fullSize = Size(1160, 740);
  static const Size _popoverSize = Size(308, 412);

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.addListener(this);
      trayManager.addListener(this);
      _initSystemTray();
    }
  }

  Future<void> _initSystemTray() async {
    try {
      await trayManager.setIcon(
        Platform.isWindows
            ? 'assets/branding/bbbl_tray.ico'
            : 'assets/branding/bbbl_logo.png',
      );
      await trayManager.setToolTip('BBBL');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show_app', label: 'Show BBBL'),
            MenuItem.separator(),
            MenuItem(key: 'quit_app', label: 'Quit BBBL'),
          ],
        ),
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  Future<void> onWindowClose() async {
    if (_trayPopoverMode) {
      await _hideToTray();
      return;
    }
    await _handleCloseRequest();
  }

  @override
  Future<void> onWindowBlur() async {
    // Auto-dismiss compact tray popover when user clicks elsewhere on desktop
    if (_trayPopoverMode) {
      await _hideToTray();
    }
  }

  @override
  Future<void> onTrayIconMouseDown() async {
    final visible = await windowManager.isVisible();
    if (visible && _trayPopoverMode) {
      await _hideToTray();
      return;
    }
    if (visible && !_trayPopoverMode) {
      await _showTrayPopover();
      return;
    }
    await _showTrayPopover();
  }

  @override
  Future<void> onTrayIconRightMouseDown() async {
    await trayManager.popUpContextMenu();
  }

  @override
  Future<void> onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'show_app') {
      await _restoreFullWindow();
    } else if (menuItem.key == 'quit_app') {
      await _quitCompletely();
    }
  }

  Future<void> _showTrayPopover() async {
    setState(() => _trayPopoverMode = true);
    await windowManager.setSkipTaskbar(true);
    await windowManager.setAlwaysOnTop(true);
    await windowManager.setResizable(false);
    await windowManager.setMinimumSize(_popoverSize);
    await windowManager.setSize(_popoverSize);
    await windowManager.setAlignment(Alignment.bottomRight);
    // Slight margin above Windows taskbar
    final pos = await windowManager.getPosition();
    await windowManager.setPosition(Offset(pos.dx - 16, pos.dy - 58));
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _hideToTray() async {
    setState(() => _trayPopoverMode = false);
    await windowManager.setAlwaysOnTop(false);
    await windowManager.hide();
    await windowManager.setSkipTaskbar(true);
  }

  Future<void> _restoreFullWindow() async {
    setState(() => _trayPopoverMode = false);
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setSkipTaskbar(false);
    await windowManager.setResizable(true);
    await windowManager.setMinimumSize(const Size(880, 600));
    await windowManager.setSize(_fullSize);
    await windowManager.center();
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _quitCompletely() async {
    await trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  Future<void> _handleCloseRequest() async {
    if (_closeDialogOpen) return;
    final ctx = widget.navigatorKey.currentContext ?? context;
    _closeDialogOpen = true;
    final choice = await showBbblCloseDialog(ctx);
    _closeDialogOpen = false;
    if (!mounted) return;

    switch (choice) {
      case CloseDialogChoice.minimizeToTray:
        await _hideToTray();
        break;
      case CloseDialogChoice.quitApp:
        await _quitCompletely();
        break;
      case CloseDialogChoice.cancel:
      case null:
        break;
    }
  }

  void _openAnimatedDialog(Widget dialog) {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dialog',
      barrierColor: const Color(0xA6000000),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => dialog,
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    if (_trayPopoverMode) {
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: BbblTrayPopover(
          key: const ValueKey('tray_popover'),
          controller: c,
          onShowApp: _restoreFullWindow,
          onQuitApp: _quitCompletely,
        ),
      );
    }

    if (!c.initialized) {
      return Scaffold(
        backgroundColor: BbblColors.bg,
        body: Column(
          children: [
            CustomTitleBar(
              controller: c,
              onRequestClose: _handleCloseRequest,
            ),
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(
                        'assets/branding/bbbl_logo.png',
                        width: 72,
                        height: 72,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: BbblColors.bg,
      body: Column(
        children: [
          CustomTitleBar(
            controller: c,
            onRequestClose: _handleCloseRequest,
          ),
          Expanded(
            child: Stack(
              children: [
                Row(
                  children: [
                    PresenceSidebar(
                      controller: c,
                      onOpenSettings: () => _openAnimatedDialog(
                        SettingsModal(controller: c),
                      ),
                      onOpenSchedules: () => _openAnimatedDialog(
                        SchedulesDrawer(controller: c),
                      ),
                    ),
                    Expanded(
                      child: ChatPanel(
                        controller: c,
                        onOpenSettings: () => _openAnimatedDialog(
                          SettingsModal(controller: c),
                        ),
                      ),
                    ),
                  ],
                ),
                // Telegram Desktop-style smooth bottom-right notification overlay
                Positioned(
                  right: 18,
                  bottom: 18,
                  child: BbblToast(
                    notice: c.activeToast,
                    onDismiss: c.dismissToast,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
