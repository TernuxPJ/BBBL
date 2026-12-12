import 'package:flutter/material.dart';
import 'core/app_controller.dart';
import 'core/theme/bbbl_theme.dart';
import 'features/chat/chat_panel.dart';
import 'features/presence/presence_sidebar.dart';
import 'features/schedules/schedules_drawer.dart';
import 'features/settings/settings_modal.dart';
import 'widgets/bbbl_toast.dart';

/// Root BBBL MaterialApp and responsive desktop shell.
class BbblApp extends StatefulWidget {
  const BbblApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<BbblApp> createState() => _BbblAppState();
}

class _BbblAppState extends State<BbblApp> {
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
      title: 'BBBL',
      debugShowCheckedModeBanner: false,
      theme: BbblTheme.build(),
      home: _BbblHomeShell(controller: widget.controller),
    );
  }
}

class _BbblHomeShell extends StatelessWidget {
  const _BbblHomeShell({required this.controller});

  final AppController controller;

  void _openSettings(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => SettingsModal(controller: controller),
    );
  }

  void _openSchedules(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => SchedulesDrawer(controller: controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!controller.initialized) {
      return Scaffold(
        backgroundColor: BbblColors.bg,
        body: Center(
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
      );
    }

    final toast = controller.activeToast;

    return Scaffold(
      backgroundColor: BbblColors.bg,
      body: Stack(
        children: [
          Row(
            children: [
              PresenceSidebar(
                controller: controller,
                onOpenSettings: () => _openSettings(context),
                onOpenSchedules: () => _openSchedules(context),
              ),
              Expanded(
                child: ChatPanel(
                  controller: controller,
                  onOpenSettings: () => _openSettings(context),
                ),
              ),
            ],
          ),
          if (toast != null)
            Positioned(
              top: 16,
              right: 20,
              child: BbblToast(
                notice: toast,
                onDismiss: controller.dismissToast,
              ),
            ),
        ],
      ),
    );
  }
}
