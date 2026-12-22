import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/constants/accounting_constants.dart';
import 'core/device/due_reminders.dart';
import 'core/device/launch_tasks.dart';
import 'core/state/ledger_controller.dart';
import 'core/storage/vault_file_store.dart';
import 'ui/l10n/material.dart';
import 'ui/screens/app_shell.dart';
import 'ui/screens/bill_editor_screen.dart';
import 'ui/screens/profile_gate_screen.dart';
import 'ui/screens/vault_gate_screen.dart';
import 'ui/sheets/quick_entry_sheet.dart';
import 'ui/sheets/shared_file_sheet.dart';
import 'ui/theme/app_theme.dart';
import 'ui/widgets/attachments.dart';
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
    widget.controller.addListener(_watchLanguage);
    HardwareKeyboard.instance.addHandler(_onKey);
    _used();
    VaultFileStore.onFileOpened(_openTappedFile);
    LaunchTasks.onChosen(_takeTask);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openTappedFile();
      _takeTask();
    });
  }

  /// What waits for a file to be open: something shared from another app, or a tap on the home screen.
  void Function(BuildContext context)? _waiting;

  Future<void> _takeTask() async {
    final task = await LaunchTasks.take();
    if (task == null) return;
    void entry(BuildContext context, VoucherType type) =>
        showSmrtSheet<void>(context: context, builder: (_) => QuickEntrySheet(initialType: type));
    _waiting = switch (task) {
      LaunchTask.gave => (c) => entry(c, VoucherType.youGave),
      LaunchTask.got => (c) => entry(c, VoucherType.youGot),
      LaunchTask.expense => (c) => entry(c, VoucherType.cashOut),
      LaunchTask.bill => openBillEditor,
    };
    _showWaiting();
  }

  void _showWaiting() {
    final context = _navigator.currentContext, what = _waiting;
    if (context == null || what == null || !_isOpen) return;
    _waiting = null;
    widget.controller.canCreate ? what(context) : showSmrtSnack(context, 'This profile may not add entries.', isError: true);
  }

  /// Opens a file that was tapped in Files or a file manager, or shared to this app.
  Future<void> _openTappedFile() async {
    final context = _navigator.currentContext;
    if (context == null) return;
    await runWithFeedback(context, () async {
      final file = await VaultFileStore.takeOpenedFile();
      if (file == null || !context.mounted) return;
      if (await attachmentOf(file.fileName, file.bytes) case final shared?) {
        _waiting = (c) => showSmrtSheet<void>(context: c, builder: (_) => SharedFileSheet(shared));
        if (!_isOpen && context.mounted) showSmrtSnack(context, 'Open your file to add what you shared.');
        return _showWaiting();
      }
      if (!context.mounted) return;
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

  AppLanguage _shownIn = Tr.language;

  /// Everything on the screen is written again, also what does not change otherwise.
  void _watchLanguage() {
    if (_shownIn == Tr.language) return;
    _shownIn = Tr.language;
    void again(Element e) {
      e.markNeedsBuild();
      e.visitChildren(again);
    }

    (context as Element).visitChildren(again);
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
    if (!_wasOpen && open) {
      unawaited(_updateReminders());
      WidgetsBinding.instance.addPostFrameCallback((_) => _showWaiting());
    }
    _wasOpen = open;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_closeSheetsOnLock);
    widget.controller.removeListener(_watchIdle);
    widget.controller.removeListener(_watchLanguage);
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
          final look = widget.controller.look;
          return MaterialApp(
            title: 'SMRT Ledger',
            navigatorKey: _navigator,
            debugShowCheckedModeBanner: false,
            // English as in India, for dates in the calendar.
            locale: Tr.language == AppLanguage.english ? const Locale('en', 'IN') : Locale(Tr.language.code),
            supportedLocales: [const Locale('en', 'IN'), for (final l in AppLanguage.values) Locale(l.code)],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: SmrtTheme.build(Brightness.light, highContrast: look.highContrast),
            darkTheme: SmrtTheme.build(Brightness.dark, highContrast: look.highContrast),
            // When the system asks for contrast, everything does.
            highContrastTheme: SmrtTheme.build(Brightness.light, highContrast: true),
            highContrastDarkTheme: SmrtTheme.build(Brightness.dark, highContrast: true),
            themeMode: widget.controller.themeMode,
            builder: (context, child) => Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => _used(),
              onPointerSignal: (_) => _used(),
              onPointerHover: (_) => _used(),
              child: look.textScale == 1
                  ? child
                  : MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        textScaler: TextScaler.linear(MediaQuery.textScalerOf(context).scale(10) / 10 * look.textScale),
                      ),
                      child: child!,
                    ),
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
