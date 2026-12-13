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

/// Root BBBL MaterialApp with custom titlebar, monochrome close modal with
/// remembered preference, strict tray read-receipt gating, and native Win32 overlays.
///
/// NOTE: [BbblApp] intentionally does NOT listen to [AppController] at the
/// [MaterialApp] level so high-frequency chat/presence updates never rebuild the root navigator.
class BbblApp extends StatefulWidget {
  const BbblApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<BbblApp> createState() => _BbblAppState();
}

class _BbblAppState extends State<BbblApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  late final ThemeData _theme = BbblTheme.build();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'BBBL',
      debugShowCheckedModeBanner: false,
      theme: _theme,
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
  int _lastUnreadTooltipCount = -1;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdated);
    widget.controller.unreadCountNotifier.addListener(_onUnreadCountChanged);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.addListener(this);
      trayManager.addListener(this);
      _initSystemTray();
      _bindNativeOverlays();
    }
  }

  void _onUnreadCountChanged() {
    final unread = widget.controller.unreadCountNotifier.value;
    if (unread == _lastUnreadTooltipCount) return;
    _lastUnreadTooltipCount = unread;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      unawaited(
        trayManager
            .setToolTip(unread > 0 ? 'BBBL ($unread unread)' : 'BBBL')
            .catchError((_) {}),
      );
    }
    _syncNativeTrayState(force: true);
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
    widget.controller.unreadCountNotifier.removeListener(_onUnreadCountChanged);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  void _onControllerUpdated() {
    if (!Platform.isWindows) return;

    _syncNativeTrayState();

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
    final unread = c.unreadCount;
    final friend = c.friendPresence;
    if (unread > 0) {
      final who = friend?.displayName ?? 'Partner';
      return '$unread unread · $who';
    }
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

    final sig =
        '$connected|$subtitle|$statusLabel|$roomCode|$autoGameDetect|$notificationsEnabled';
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
    widget.controller.setWindowState(
      visible: true,
      focused: true,
      inTray: false,
    );
  }

  @override
  void onWindowBlur() {
    widget.controller.setWindowState(focused: false);
  }

  @override
  void onWindowMinimize() {
    widget.controller.setWindowState(visible: false, focused: false);
  }

  @override
  void onWindowRestore() {
    widget.controller.setWindowState(
      visible: true,
      focused: true,
      inTray: false,
    );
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
    widget.controller.setWindowState(
      visible: false,
      focused: false,
      inTray: true,
    );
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
    // Small microtask delay so OS foreground HWND updates before flushing read receipts
    Future<void>.delayed(const Duration(milliseconds: 60), () {
      if (mounted) {
        widget.controller.setWindowState(
          visible: true,
          focused: true,
          inTray: false,
        );
      }
    });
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
    final pref = widget.controller.settings.closeActionPreference;
    if (pref == 'tray') {
      await _hideToTray();
      return;
    }
    if (pref == 'quit') {
      await _quitCompletely();
      return;
    }

    if (_closeDialogOpen) return;
    final ctx = widget.navigatorKey.currentContext ?? context;
    _closeDialogOpen = true;
    final result = await showBbblCloseDialog(ctx);
    _closeDialogOpen = false;
    if (!mounted || result == null) return;

    if (result.rememberChoice) {
      final savedPref = result.choice == CloseDialogChoice.minimizeToTray
          ? 'tray'
          : (result.choice == CloseDialogChoice.quitApp ? 'quit' : 'ask');
      if (savedPref != 'ask') {
        await widget.controller.updateSettings(
          widget.controller.settings.copyWith(closeActionPreference: savedPref),
        );
      }
    }

    switch (result.choice) {
      case CloseDialogChoice.minimizeToTray:
        await _hideToTray();
        break;
      case CloseDialogChoice.quitApp:
        await _quitCompletely();
        break;
      case CloseDialogChoice.cancel:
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

    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: BbblColors.bg,
          body: BbblAmbientCanvas(
            child: Column(
              children: [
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
                                  cacheWidth: 128,
                                  cacheHeight: 128,
                                ),
                              ),
                              const SizedBox(height: 16),
                              const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: BbblColors.textPrimary,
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
      },
    );
  }
}
