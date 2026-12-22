import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/device/due_reminders.dart';
import 'core/state/ledger_controller.dart';
import 'core/storage/vault_file_store.dart';
import 'ui/screens/app_shell.dart';
import 'ui/screens/profile_gate_screen.dart';
import 'ui/screens/vault_gate_screen.dart';
import 'ui/theme/app_theme.dart';
import 'ui/widgets/common_widgets.dart';
import 'ui/widgets/save_status_banner.dart';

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

  /// Locks a file that is open and not used. Every touch and key starts it again.
  Timer? _idle;
  int _idleMinutes = 0;
  final _navigator = GlobalKey<NavigatorState>();
  late bool _wasOpen = _isOpen;

  bool get _isOpen =>
      widget.controller.isUnlocked && !widget.controller.needsProfileChoice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_closeSheetsOnLock);
    widget.controller.addListener(_watchIdle);
    HardwareKeyboard.instance.addHandler(_onKey);
    _used();
    VaultFileStore.onFileOpened(_openTappedFile);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openTappedFile());
  }

  /// Opens a file that was tapped in Files or a file manager.
  Future<void> _openTappedFile() async {
    final context = _navigator.currentContext;
    if (context == null) return;
    await runWithFeedback(context, () async {
      final file = await VaultFileStore.takeOpenedFile();
      if (file == null || !context.mounted) return;
      if (widget.controller.isUnlocked) {
        final go = await showDialog<bool>(
          context: context,
          builder: (dCtx) => AlertDialog(
            title: Text('Open ${file.fileName}?'),
            content: Text(
              '${widget.controller.profile.businessName} will be saved and locked first.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: const Text('Open'),
              ),
            ],
          ),
        );
        if (go != true || !context.mounted) return;
        await lockWithCare(context);
      }
      if (!widget.controller.isUnlocked && context.mounted) await openPickedFile(context, file);
    });
  }

  bool _onKey(KeyEvent _) {
    _used();
    return false;
  }

  void _used() {
    _idle?.cancel();
    _idleMinutes = widget.controller.autoLockMinutes;
    _idle = _idleMinutes == 0 || !widget.controller.isUnlocked
        ? null
        : Timer(Duration(minutes: _idleMinutes), () => unawaited(widget.controller.lockVault()));
  }

  void _watchIdle() {
    final isOn = _idle?.isActive ?? false;
    if (isOn != (widget.controller.isUnlocked && widget.controller.autoLockMinutes > 0) ||
        _idleMinutes != widget.controller.autoLockMinutes) {
      _used();
    }
  }

  /// Sheets and dialogs sit above the home screen, so locking has to close them too.
  void _closeSheetsOnLock() {
    final open = _isOpen;
    if (_wasOpen && !open) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
      // Pictures from the file must not stay in memory after it is locked.
      PartyAvatar.forgetPhotos();
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    }
    if (!_wasOpen && open) unawaited(_updateReminders());
    _wasOpen = open;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_closeSheetsOnLock);
    widget.controller.removeListener(_watchIdle);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _idle?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = widget.controller;
    if (!ctrl.isUnlocked) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(ctrl.saveNow());
      unawaited(_updateReminders());
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed && _pausedAt != null) {
      final elapsed = DateTime.now().difference(_pausedAt!).inMinutes;
      _pausedAt = null;
      if (ctrl.autoLockMinutes > 0 && elapsed >= ctrl.autoLockMinutes) {
        unawaited(ctrl.lockVault());
      } else {
        unawaited(ctrl.saveNow());
      }
    }
  }

  /// Sets the notifications for payments that fall due, if the user turned them on.
  Future<void> _updateReminders() async {
    final ctrl = widget.controller;
    final file = ctrl.activeVaultRef?.id;
    if (file == null || !_isOpen || !ctrl.canViewBusinessTotals) return;
    final counts = ctrl.getDueCounts(days: DueReminders.daysAhead);
    try {
      await dueReminders.update(file, counts);
    } catch (e) {
      debugPrint('Reminders were not updated: $e');
    }
  }

  /// Desktop: the window is being closed.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (await widget.controller.lockVault()) return AppExitResponse.exit;
    final context = _navigator.currentContext;
    if (context != null && context.mounted) await lockWithCare(context);
    return widget.controller.isUnlocked ? AppExitResponse.cancel : AppExitResponse.exit;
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
            builder: (context, child) => Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => _used(),
              onPointerSignal: (_) => _used(),
              onPointerHover: (_) => _used(),
              child: child,
            ),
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
