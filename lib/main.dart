import 'dart:async';

import 'package:flutter/material.dart';

import 'core/state/ledger_controller.dart';
import 'ui/screens/app_shell.dart';
import 'ui/screens/profile_gate_screen.dart';
import 'ui/screens/vault_gate_screen.dart';
import 'ui/theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = LedgerController();
  await controller.initialize();
  runApp(SmrtLedgerApp(controller: controller));
}

class SmrtLedgerApp extends StatefulWidget {
  final LedgerController controller;
  const SmrtLedgerApp({super.key, required this.controller});

  @override
  State<SmrtLedgerApp> createState() => _SmrtLedgerAppState();
}

class _SmrtLedgerAppState extends State<SmrtLedgerApp>
    with WidgetsBindingObserver {
  DateTime? _pausedAt;
  final _navigator = GlobalKey<NavigatorState>();
  late bool _wasOpen = _isOpen;

  bool get _isOpen =>
      widget.controller.isUnlocked && !widget.controller.needsProfileChoice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_closeSheetsOnLock);
  }

  /// Sheets and dialogs sit above the home screen, so locking has to close them too.
  void _closeSheetsOnLock() {
    final open = _isOpen;
    if (_wasOpen && !open) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
    _wasOpen = open;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_closeSheetsOnLock);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = widget.controller;
    if (!ctrl.isUnlocked) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed && _pausedAt != null) {
      final elapsed = DateTime.now().difference(_pausedAt!).inMinutes;
      _pausedAt = null;
      if (ctrl.autoLockMinutes > 0 && elapsed >= ctrl.autoLockMinutes) {
        unawaited(ctrl.lockVault());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return LedgerScope(
      controller: widget.controller,
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          return MaterialApp(
            title: 'SMRT Ledger',
            navigatorKey: _navigator,
            debugShowCheckedModeBanner: false,
            theme: SmrtTheme.build(Brightness.light),
            darkTheme: SmrtTheme.build(Brightness.dark),
            themeMode: widget.controller.themeMode,
            home: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: !widget.controller.isUnlocked
                  ? const VaultGateScreen(key: ValueKey('vault_gate'))
                  : widget.controller.needsProfileChoice
                      ? const ProfileGateScreen(key: ValueKey('profile_gate'))
                      : const AppShell(key: ValueKey('app_shell')),
            ),
          );
        },
      ),
    );
  }
}
