import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import '../core/app_controller.dart';
import '../core/theme/bbbl_theme.dart';
import '../services/ws_service.dart';
import 'bbbl_icon.dart';

/// Custom frameless Obsidian titlebar with DragToMoveArea and animated Min/Max/Close controls.
class CustomTitleBar extends StatefulWidget {
  const CustomTitleBar({
    super.key,
    required this.controller,
    required this.onRequestClose,
  });

  final AppController controller;
  final VoidCallback onRequestClose;

  @override
  State<CustomTitleBar> createState() => _CustomTitleBarState();
}

class _CustomTitleBarState extends State<CustomTitleBar> with WindowListener {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _syncMaximized();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _syncMaximized() async {
    final max = await windowManager.isMaximized();
    if (mounted && max != _isMaximized) {
      setState(() => _isMaximized = max);
    }
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _isMaximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _isMaximized = false);
  }

  Future<void> _toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final connected = c.connectionState == WsConnectionState.connected;

    return Container(
      height: 38,
      decoration: const BoxDecoration(
        color: BbblColors.bg,
        border: Border(bottom: BorderSide(color: BbblColors.borderSubtle)),
      ),
      child: Row(
        children: [
          // Draggable area (supports double-click to maximize/restore)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onDoubleTap: _toggleMaximize,
              child: DragToMoveArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Image.asset(
                          'assets/branding/bbbl_logo.png',
                          width: 18,
                          height: 18,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'BBBL',
                        style: TextStyle(
                          fontFamily: BbblTheme.fontSans,
                          fontFamilyFallback: BbblTheme.fontFallback,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: BbblColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: BbblColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: BbblColors.borderSubtle),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: connected ? BbblColors.online : BbblColors.textMuted,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              c.settings.roomCode,
                              style: BbblTheme.monoStyle(
                                fontSize: 10.5,
                                color: BbblColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Custom Window Controls: Minimize, Maximize/Restore, Close
          _TitleBarButton(
            tooltip: 'Minimize',
            iconName: 'minimize',
            onTap: () => windowManager.minimize(),
          ),
          _TitleBarButton(
            tooltip: _isMaximized ? 'Restore' : 'Maximize',
            iconName: _isMaximized ? 'restore' : 'maximize',
            onTap: _toggleMaximize,
          ),
          _TitleBarButton(
            tooltip: 'Close',
            iconName: 'close',
            isClose: true,
            onTap: widget.onRequestClose,
          ),
        ],
      ),
    );
  }
}

class _TitleBarButton extends StatefulWidget {
  const _TitleBarButton({
    required this.tooltip,
    required this.iconName,
    required this.onTap,
    this.isClose = false,
  });

  final String tooltip;
  final String iconName;
  final VoidCallback onTap;
  final bool isClose;

  @override
  State<_TitleBarButton> createState() => _TitleBarButtonState();
}

class _TitleBarButtonState extends State<_TitleBarButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? (widget.isClose ? const Color(0xFFD92D20) : BbblColors.surfaceHover)
        : Colors.transparent;
    final fg = _hovered
        ? Colors.white
        : BbblColors.textSecondary;

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            width: 46,
            height: 38,
            color: bg,
            alignment: Alignment.center,
            child: BbblIcon(
              widget.iconName,
              size: 13.5,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
