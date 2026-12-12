import 'dart:async';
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
import 'services/win32_desktop_helper.dart';
import 'widgets/bbbl_glass.dart';
import 'widgets/bbbl_toast.dart';
import 'widgets/close_action_dialog.dart';
import 'widgets/custom_title_bar.dart';
import 'widgets/tray_popover.dart';

enum _ShellMode {
  fullApp,
  trayPopover,
  desktopToast,
}

/// Root BBBL MaterialApp with custom titlebar, OryvexVPN-style close modal & taskbar tray popover,
/// and Telegram Desktop-style floating desktop notifications (zero default Windows toasts).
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
  _ShellMode _mode = _ShellMode.fullApp;
  bool _isHiddenInTray = false;
  bool _wasMaximized = false;
  bool _closeDialogOpen = false;
  bool _windowBusy = false;
  DateTime? _popoverOpenedAt;
  int? _lastHandledToastId;
  Timer? _hideToastTimer;

  static const Size _fullSize = Size(1160, 740);
  static const Size _popoverSize = Size(312, 424);
  static const Size _desktopToastSize = Size(364, 108);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdated);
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
      await trayManager.setToolTip('BBBL — Private Desktop Chat');
    } catch (_) {}
  }

  @override
  void dispose() {
    _hideToastTimer?.cancel();
    widget.controller.removeListener(_onControllerUpdated);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  /// Watches for incoming Telegram-style notifications while BBBL is hidden in the tray
  /// or minimized, and pops up BBBL's own floating borderless desktop notification card.
  void _onControllerUpdated() {
    final toast = widget.controller.activeToast;

    if (toast != null && toast.id != _lastHandledToastId) {
      _lastHandledToastId = toast.id;
      _maybeShowFloatingDesktopToast();
    } else if (toast == null && _mode == _ShellMode.desktopToast) {
      _hideToastTimer?.cancel();
      _hideToastTimer = Timer(const Duration(milliseconds: 240), () {
        if (mounted &&
            _mode == _ShellMode.desktopToast &&
            widget.controller.activeToast == null) {
          _hideToTray();
        }
      });
    }
  }

  Future<void> _maybeShowFloatingDesktopToast() async {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
    if (_mode == _ShellMode.trayPopover) return;

    final visible = await windowManager.isVisible();
    final minimized = await windowManager.isMinimized();

    // Only switch to standalone floating desktop toast if the main app is hidden or minimized
    if (!visible || minimized || _isHiddenInTray || _mode == _ShellMode.desktopToast) {
      await _showFloatingDesktopToast();
    }
  }

  Future<void> _showFloatingDesktopToast() async {
    if (_windowBusy) return;
    _windowBusy = true;
    try {
      _hideToastTimer?.cancel();
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      if (await windowManager.isMaximized()) {
        _wasMaximized = true;
        await windowManager.unmaximize();
      }
      if (mounted) {
        setState(() {
          _mode = _ShellMode.desktopToast;
          _isHiddenInTray = false;
        });
      }
      await windowManager.setSkipTaskbar(true);
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setResizable(false);
      await windowManager.setMinimumSize(_desktopToastSize);
      await windowManager.setMaximumSize(_desktopToastSize);
      await windowManager.setSize(_desktopToastSize);
      final pos = Win32DesktopHelper.getBottomRightToastPosition(_desktopToastSize);
      await windowManager.setPosition(pos);
      await windowManager.show(inactive: true);
    } catch (_) {
    } finally {
      _windowBusy = false;
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (_mode == _ShellMode.trayPopover || _mode == _ShellMode.desktopToast) {
      await _hideToTray();
      return;
    }
    await _handleCloseRequest();
  }

  @override
  Future<void> onWindowBlur() async {
    // Auto-dismiss compact OryvexVPN-style tray popover when user clicks elsewhere on desktop.
    // Guard against the initial 450ms focus handshake when clicking the Windows tray icon.
    if (_mode == _ShellMode.trayPopover) {
      final openedAt = _popoverOpenedAt;
      if (openedAt != null &&
          DateTime.now().difference(openedAt) < const Duration(milliseconds: 450)) {
        return;
      }
      await _hideToTray();
    }
  }

  @override
  Future<void> onTrayIconMouseDown() async {
    await _toggleTrayPopover();
  }

  @override
  Future<void> onTrayIconRightMouseDown() async {
    // Always open BBBL's custom OryvexVPN-style popover instead of Windows' default grey menu
    await _toggleTrayPopover();
  }

  Future<void> _toggleTrayPopover() async {
    if (_windowBusy) return;
    final visible = await windowManager.isVisible();
    if (visible && _mode == _ShellMode.trayPopover) {
      await _hideToTray();
      return;
    }
    await _showTrayPopover();
  }

  Future<void> _showTrayPopover() async {
    if (_windowBusy) return;
    _windowBusy = true;
    try {
      _hideToastTimer?.cancel();
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      if (await windowManager.isMaximized()) {
        _wasMaximized = true;
        await windowManager.unmaximize();
      }
      _popoverOpenedAt = DateTime.now();
      if (mounted) {
        setState(() {
          _mode = _ShellMode.trayPopover;
          _isHiddenInTray = false;
        });
      }
      await windowManager.setSkipTaskbar(true);
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setResizable(false);
      await windowManager.setMinimumSize(_popoverSize);
      await windowManager.setMaximumSize(_popoverSize);
      await windowManager.setSize(_popoverSize);
      final pos = Win32DesktopHelper.getTrayPopoverPosition(_popoverSize);
      await windowManager.setPosition(pos);
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {
    } finally {
      _windowBusy = false;
    }
  }

  Future<void> _hideToTray() async {
    if (_windowBusy) return;
    _windowBusy = true;
    try {
      _hideToastTimer?.cancel();
      if (mounted) {
        setState(() {
          _mode = _ShellMode.fullApp;
          _isHiddenInTray = true;
        });
      }
      await windowManager.setAlwaysOnTop(false);
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
    } catch (_) {
    } finally {
      _windowBusy = false;
    }
  }

  Future<void> _restoreFullWindow() async {
    if (_windowBusy) return;
    _windowBusy = true;
    try {
      _hideToastTimer?.cancel();
      if (mounted) {
        setState(() {
          _mode = _ShellMode.fullApp;
          _isHiddenInTray = false;
        });
      }
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setSkipTaskbar(false);
      await windowManager.setResizable(true);
      await windowManager.setMinimumSize(const Size(880, 600));
      await windowManager.setMaximumSize(const Size(10000, 10000));
      await windowManager.setSize(_fullSize);
      await windowManager.center();
      await windowManager.show();
      if (_wasMaximized) {
        _wasMaximized = false;
        await windowManager.maximize();
      }
      await windowManager.focus();
    } catch (_) {
    } finally {
      _windowBusy = false;
    }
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
    showBbblAnimatedDialog<void>(
      context: context,
      barrierLabel: 'Dialog',
      builder: (_) => dialog,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    // 1. OryvexVPN-style custom taskbar tray popover
    if (_mode == _ShellMode.trayPopover) {
      return BbblTrayPopover(
        key: const ValueKey('tray_popover'),
        controller: c,
        onShowApp: _restoreFullWindow,
        onQuitApp: _quitCompletely,
      );
    }

    // 2. Telegram Desktop-style standalone floating bottom-right notification
    if (_mode == _ShellMode.desktopToast) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: const EdgeInsets.all(2),
          child: BbblToast(
            notice: c.activeToast,
            isFloatingDesktop: true,
            onTap: () {
              c.dismissToast();
              _restoreFullWindow();
            },
            onDismiss: () {
              c.dismissToast();
              _hideToTray();
            },
          ),
        ),
      );
    }

    // 3. Full BBBL Desktop Window (Tier 1 Liquid Glass Ambient Canvas)
    return Scaffold(
      backgroundColor: BbblColors.bg,
      body: BbblAmbientCanvas(
        child: Column(
        children: [
          // Custom frameless Obsidian TitleBar with custom Min / Max / Close controls
          CustomTitleBar(
            controller: c,
            onRequestClose: _handleCloseRequest,
          ),
          Expanded(
            child: !c.initialized
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.asset(
                            'assets/branding/bbbl_logo.png',
                            width: 64,
                            height: 64,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: BbblColors.accentCyan,
                          ),
                        ),
                      ],
                    ),
                  )
                : Stack(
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

                      // Telegram Desktop-style bottom-right animated notification toast
                      Positioned(
                        bottom: 18,
                        right: 18,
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
      ),
    );
  }
}
