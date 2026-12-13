import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'core/app_controller.dart';
import 'core/models/user_presence.dart';
import 'core/theme/bbbl_theme.dart';
import 'core/utils/formatters.dart';
import 'features/chat/chat_panel.dart';
import 'features/presence/presence_sidebar.dart';
import 'features/schedules/schedules_drawer.dart';
import 'features/proxy/proxy_settings_dialog.dart';
import 'features/settings/settings_modal.dart';
import 'services/native_overlay_service.dart';
import 'services/ws_service.dart';
import 'widgets/bbbl_glass.dart';
import 'widgets/bbbl_toast.dart';
import 'widgets/close_action_dialog.dart';
import 'widgets/custom_title_bar.dart';

/// Root BBBL MaterialApp with custom titlebar, OryvexVPN-style close modal,
/// independent native Win32 taskbar tray popover (never touches/closes the main window),
/// and independent native Win32 Telegram Desktop-style floating notifications.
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
  bool _closeDialogOpen = false;
  bool _isQuitting = false;
  int? _lastNativeToastId;
  String _lastTraySignature = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdated);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.addListener(this);
      trayManager.addListener(this);
      _initSystemTray();
      _bindNativeOverlays();
    }
  }

  void _bindNativeOverlays() {
    NativeOverlayService.setActionHandler(
      onToastClicked: () {
        widget.controller.dismissToast();
        _restoreFullWindow();
      },
      onTrayAction: (action) async {
        final c = widget.controller;
        switch (action) {
          case 'show_app':
            await _restoreFullWindow();
            break;
          case 'quit_app':
            Future.microtask(_quitCompletely);
            break;
          case 'primary_action':
            if (c.connectionState == WsConnectionState.connected) {
              c.sendNudge('Hey! Are you around?');
            } else {
              c.connectRelay();
            }
            break;
          case 'toggle_game_detect':
            unawaited(
              c.updateSettings(
                c.settings.copyWith(autoGameDetect: !c.settings.autoGameDetect),
              ),
            );
            break;
          case 'toggle_notifications':
            unawaited(
              c.updateSettings(
                c.settings.copyWith(
                  notificationsEnabled: !c.settings.notificationsEnabled,
                ),
              ),
            );
            break;
          case 'cycle_status':
            _cycleStatus();
            break;
          case 'copy_room':
            await Clipboard.setData(ClipboardData(text: c.settings.roomCode));
            c.showToast(
              title: 'Room Code Copied',
              message: 'Copied ${c.settings.roomCode} to clipboard.',
            );
            break;
          case 'test_toast':
            c.playTestChime();
            break;
        }
      },
    );
  }

  void _cycleStatus() {
    const order = <PresenceStatus>[
      PresenceStatus.online,
      PresenceStatus.busy,
      PresenceStatus.afk,
      PresenceStatus.out,
    ];
    final cur = widget.controller.selfPresence;
    final idx = order.indexOf(cur.status);
    final next = order[(idx + 1) % order.length];
    widget.controller.updatePresence(
      status: next,
      location: next == PresenceStatus.online ? 'At Desk' : cur.location,
      customNote: cur.customNote,
      returnAt: next == PresenceStatus.online ? null : cur.returnAt,
    );
  }

  Future<void> _initSystemTray() async {
    try {
      await trayManager.setIcon(
        Platform.isWindows
            ? 'assets/branding/bbbl_tray.ico'
            : 'assets/branding/bbbl_logo.png',
      );
      await trayManager.setToolTip('BBBL');
    } catch (_) {}
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerUpdated);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  void _onControllerUpdated() {
    if (!Platform.isWindows) return;

    // 1. Live-refresh the native tray popover if it's open
    _syncNativeTrayState();

    // 2. Always show independent Telegram Desktop-style native floating notification
    //    (works identically whether BBBL is open, minimized, or hidden in the system tray!)
    final toast = widget.controller.activeToast;
    if (toast != null && toast.id != _lastNativeToastId) {
      _lastNativeToastId = toast.id;
      if (widget.controller.settings.notificationsEnabled) {
        NativeOverlayService.showDesktopToast(
          title: toast.title,
          body: toast.message,
          timeText: BbblFormatters.formatMessageTime(toast.timestamp),
          isError: toast.isError,
          avatarData: toast.senderAvatar,
        );
      }
    }
  }

  String _traySubtitle() {
    final c = widget.controller;
    final friend = c.friendPresence;
    if (friend != null) {
      return '${friend.displayName} · ${friend.status.label}';
    }
    return 'Room ${c.settings.roomCode} · Waiting';
  }

  void _syncNativeTrayState({bool force = false}) {
    final c = widget.controller;
    final connected = c.connectionState == WsConnectionState.connected;
    final subtitle = _traySubtitle();
    final statusLabel = c.selfPresence.status.label;
    final roomCode = c.settings.roomCode;
    final autoGameDetect = c.settings.autoGameDetect;
    final notificationsEnabled = c.settings.notificationsEnabled;

    final sig = '$connected|$subtitle|$statusLabel|$roomCode|$autoGameDetect|$notificationsEnabled';
    if (!force && sig == _lastTraySignature) return;
    _lastTraySignature = sig;

    NativeOverlayService.updateTrayPopover(
      connected: connected,
      subtitle: subtitle,
      statusLabel: statusLabel,
      roomCode: roomCode,
      autoGameDetect: autoGameDetect,
      notificationsEnabled: notificationsEnabled,
    );
  }

  @override
  Future<void> onWindowClose() async {
    await _handleCloseRequest();
  }

  @override
  void onWindowFocus() {
    widget.controller.setWindowActive(true);
  }

  @override
  void onWindowBlur() {
    widget.controller.setWindowActive(false);
  }

  @override
  void onWindowMinimize() {
    widget.controller.setWindowActive(false);
  }

  @override
  void onWindowRestore() {
    widget.controller.setWindowActive(true);
  }

  @override
  Future<void> onTrayIconMouseDown() async {
    await _toggleNativeTrayPopover();
  }

  @override
  Future<void> onTrayIconRightMouseDown() async {
    await _toggleNativeTrayPopover();
  }

  Future<void> _toggleNativeTrayPopover() async {
    final c = widget.controller;
    await NativeOverlayService.toggleTrayPopover(
      connected: c.connectionState == WsConnectionState.connected,
      subtitle: _traySubtitle(),
      statusLabel: c.selfPresence.status.label,
      roomCode: c.settings.roomCode,
      autoGameDetect: c.settings.autoGameDetect,
      notificationsEnabled: c.settings.notificationsEnabled,
    );
  }

  Future<void> _hideToTray() async {
    widget.controller.setWindowActive(false);
    await windowManager.hide();
    await windowManager.setSkipTaskbar(true);
  }

  Future<void> _restoreFullWindow() async {
    await windowManager.setSkipTaskbar(false);
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
    widget.controller.setWindowActive(true);
  }

  Future<void> _quitCompletely() async {
    if (_isQuitting) return;
    _isQuitting = true;
    try {
      unawaited(NativeOverlayService.hideTrayPopover());
      unawaited(NativeOverlayService.hideDesktopToast());
      await trayManager
          .destroy()
          .timeout(const Duration(milliseconds: 200), onTimeout: () {});
    } catch (_) {}
    try {
      widget.controller.dispose();
    } catch (_) {}
    exit(0);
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
                                onOpenProxy: () => _openAnimatedDialog(
                                  ProxySettingsDialog(controller: c),
                                ),
                              ),
                            ),
                          ],
                        ),

                        // Non-Windows fallback inline toast (Windows uses independent native Win32 desktop toast)
                        if (!Platform.isWindows)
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
