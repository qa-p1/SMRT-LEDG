import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device/receipt_printer.dart';
import '../../core/models/bill_settings.dart';
import '../../core/services/bill_pdf.dart';
import '../../core/state/ledger_controller.dart';
import '../l10n/material.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/sheet_parts.dart';

/// Which receipt printer this phone prints on. On a computer it says where to set one up.
class ReceiptPrinterTile extends StatefulWidget {
  const ReceiptPrinterTile({super.key});

  @override
  State<ReceiptPrinterTile> createState() => _ReceiptPrinterTileState();
}

class _ReceiptPrinterTileState extends State<ReceiptPrinterTile> {
  late Future<ReceiptPrinter?> _chosen = ReceiptPrinter.chosen();

  @override
  Widget build(BuildContext context) {
    if (!ReceiptPrinter.isSupported) {
      return const SheetNote('Add your receipt printer in the settings of this computer. It is then in the print window.');
    }
    return FutureBuilder(
      future: _chosen,
      builder: (context, found) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(LucideIcons.printer, size: 20, color: context.colors.brand),
        title: Text(found.data?.name ?? 'Choose a receipt printer'),
        subtitle: Text(found.data == null ? 'Bluetooth or cable, to print without the print window' : 'Slips go straight to this printer'),
        trailing: const Icon(LucideIcons.chevronRight, size: 17),
        onTap: () async {
          await showSmrtSheet<void>(context: context, builder: (_) => ReceiptPrinterSheet(found.data));
          if (mounted) setState(() => _chosen = ReceiptPrinter.chosen());
        },
      ),
    );
  }
}

class ReceiptPrinterSheet extends StatefulWidget {
  final ReceiptPrinter? chosen;
  const ReceiptPrinterSheet(this.chosen, {super.key});

  @override
  State<ReceiptPrinterSheet> createState() => _ReceiptPrinterSheetState();
}

class _ReceiptPrinterSheetState extends State<ReceiptPrinterSheet> {
  late ReceiptPrinter? _chosen = widget.chosen;
  List<ReceiptPrinter>? _found;
  String? _problem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_chosen == null) _look();
  }

  Future<void> _look() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      _found = await ReceiptPrinter.find();
    } catch (e) {
      _problem = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _choose(ReceiptPrinter? p) async {
    await ReceiptPrinter.choose(p);
    if (mounted) setState(() => _chosen = p);
  }

  Future<void> _test(ReceiptPrinter p) async {
    final ctrl = LedgerScope.of(context);
    final s = ctrl.billSettings;
    final paper = s.paper.isThermal ? s.paper : BillPaper.thermal58;
    setState(() => _busy = true);
    await runWithFeedback(
      context,
      () async => p.printPdf(await ctrl.sampleBillPdf(ctrl.profile, s.copyWith(paper: paper)), BillPdf.formatOf(paper)),
      success: 'Sent a sample bill to ${p.name}.',
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = _chosen;
    return SheetBody(
      title: 'Receipt printer',
      subtitle: 'For this phone only. Pair a Bluetooth printer in the settings of the phone first, if it asks for a code.',
      children: [
        if (p != null) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(p.link == 'usb' ? LucideIcons.usb : LucideIcons.bluetooth, size: 20),
            title: PlainText(p.name),
            trailing: TextButton(onPressed: _busy ? null : () => _choose(null), child: const Text('Forget')),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Cut the paper'),
            subtitle: const Text('If the printer has a cutter'),
            value: p.cuts,
            onChanged: (v) => _choose(p.copyWith(cuts: v)),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Open the cash drawer'),
            subtitle: const Text('With every slip, if a drawer is on the printer'),
            value: p.opensDrawer,
            onChanged: (v) => _choose(p.copyWith(opensDrawer: v)),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: _busy ? null : () => _test(p), child: Text(_busy ? 'Printing…' : 'Print a sample bill')),
          ),
        ] else ...[
          if (_busy) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
          if (_problem != null) SheetNote(_problem!, warning: true, icon: LucideIcons.triangleAlert),
          if (!_busy && _problem == null && (_found?.isEmpty ?? false))
            const SheetNote('No printer was found. Turn it on, keep it near, and look again.'),
          for (final f in _found ?? const <ReceiptPrinter>[])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(f.link == 'usb' ? LucideIcons.usb : LucideIcons.bluetooth, size: 20),
              title: PlainText(f.name),
              onTap: () => _choose(f),
            ),
          const SizedBox(height: 8),
          Center(child: TextButton(onPressed: _busy ? null : _look, child: const Text('Look again'))),
        ],
      ],
    );
  }
}
