import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/item.dart';
import '../../core/models/party.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../app_section.dart';
import '../commands.dart';
import '../report_menu.dart';
import '../sheets/entry_detail_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/item_widgets.dart';
import '../widgets/keys.dart';
import 'bill_detail_screen.dart';
import 'item_detail_screen.dart';

/// One box for everything: people, bills, items, entries, amounts, and whatever the app can do.
class FindScreen extends StatefulWidget {
  final void Function(AppSection) onOpen;
  final void Function(String partyId) onOpenParty;
  const FindScreen({super.key, required this.onOpen, required this.onOpenParty});

  static Future<void> open(
    BuildContext context, {
    required void Function(AppSection) onOpen,
    required void Function(String partyId) onOpenParty,
  }) async {
    final page = FindScreen(onOpen: onOpen, onOpenParty: onOpenParty);
    final size = MediaQuery.sizeOf(context);
    // The choice runs after the search has closed, so that Back does not lead to it again.
    final chosen = size.width < 720
        ? await Navigator.of(context).push<void Function(BuildContext)>(MaterialPageRoute(builder: (_) => page))
        : await showDialog<void Function(BuildContext)>(
            context: context,
            builder: (ctx) => Dialog(
              alignment: Alignment.topCenter,
              insetPadding: const EdgeInsets.fromLTRB(24, 70, 24, 24),
              backgroundColor: ctx.colors.surface,
              surfaceTintColor: Colors.transparent,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: ctx.colors.border)),
              child: SizedBox(width: 680, height: size.height * 0.7, child: page),
            ),
          );
    if (chosen != null && context.mounted) chosen(context);
  }

  @override
  State<FindScreen> createState() => _FindScreenState();
}

class _Hit {
  final IconData icon;
  final String title;
  final String about;
  final String side;
  final Color? sideColor;
  final AppKeys? keys;
  final void Function(BuildContext) run;
  const _Hit(this.icon, this.title, this.run, {this.about = '', this.side = '', this.sideColor, this.keys});
}

class _FindScreenState extends State<FindScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  Timer? _wait;
  String _asked = '';
  Found _found = const Found();
  int _marked = 0;
  final _markedKey = GlobalKey();

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _wait?.cancel();
    setState(() => _marked = 0);
    // A large book is not searched for every letter.
    _wait = Timer(const Duration(milliseconds: 120), _search);
  }

  void _search() {
    _wait?.cancel();
    if (!mounted || _asked == _text.text.trim()) return;
    setState(() {
      _asked = _text.text.trim();
      _found = LedgerScope.of(context).find(_asked);
    });
  }

  void _mark(int by, int count) {
    if (count == 0) return;
    setState(() => _marked = (_marked + by) % count);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _markedKey.currentContext;
      if (at != null) Scrollable.ensureVisible(at, alignment: 0.5);
    });
  }

  List<(String, List<_Hit>)> _groups(LedgerController ctrl) {
    final c = context.colors;
    _Hit party(PartySummary s) {
      final shows = ctrl.canViewBalances && !s.isSettled;
      return _Hit(
        LucideIcons.user,
        s.party.name,
        (_) => widget.onOpenParty(s.party.id),
        about: [s.party.phone, s.party.city].where((t) => t.isNotEmpty).join(' · '),
        side: shows ? ctrl.formatBalance(s.netBalance.abs()) : '',
        sideColor: s.isReceivable ? c.credit : c.debit,
      );
    }

    _Hit item(ItemStock s) => _Hit(
          LucideIcons.package,
          s.item.name,
          (context) => unawaited(openItem(context, s.item.id)),
          about: s.item.salePrice.isZero ? s.item.category : s.item.salePrice.format(),
          side: s.item.tracksStock ? quantityText(s.onHand, s.item.unit) : '',
        );
    _Hit command(AppCommand a) => _Hit(a.icon, a.title, a.run, keys: a.keys);

    final commands = appCommands(ctrl, onOpen: widget.onOpen);
    final asked = _text.text.trim();
    if (asked.isEmpty) {
      final reports = {
        for (final (_, icon, links) in reportMenu(ctrl, onOpenTax: () => widget.onOpen(AppSection.tax)))
          for (final r in links) r.favouriteKey: _Hit(icon, r.title, r.open),
      };
      _Hit? of(String key) {
        final at = key.indexOf(':'), id = key.substring(at + 1);
        return switch (key.substring(0, at)) {
          'party' => switch (ctrl.parties.where((s) => s.party.id == id).firstOrNull) { final s? => party(s), _ => null },
          'item' => switch (ctrl.items.where((s) => s.item.id == id).firstOrNull) { final s? => item(s), _ => null },
          'bill' => switch (ctrl.getInvoiceById(id)) {
              final b? => _Hit(LucideIcons.receiptText, '${b.invoiceType.label} ${b.invoiceNo}', (context) => unawaited(openBill(context, id)), about: b.partyName),
              _ => null,
            },
          _ => reports[key],
        };
      }

      final stars = ctrl.favourites;
      return [
        ('Favourites', [for (final k in stars) ?of(k)]),
        ('Opened lately', [for (final k in ctrl.recents) if (!stars.contains(k)) ?of(k)].take(6).toList()),
        ('What do you want to do?', [for (final a in commands.take(ctrl.canCreate ? 22 : 10)) command(a)]),
      ].where((g) => g.$2.isNotEmpty).toList();
    }

    final found = _asked == asked ? _found : const Found();
    final does = [for (final a in commands) if (a.matches(asked)) a]
      ..sort((a, b) {
        int rank(AppCommand x) => x.title.toLowerCase().startsWith(asked.toLowerCase()) ? 0 : x.title.toLowerCase().contains(asked.toLowerCase()) ? 1 : 2;
        return rank(a).compareTo(rank(b));
      });
    return [
      ('Parties', [for (final s in found.parties) party(s)]),
      (
        'Bills',
        [
          for (final b in found.bills)
            _Hit(
              LucideIcons.receiptText,
              '${b.invoiceNo} · ${b.partyName.isEmpty ? b.invoiceType.label : b.partyName}',
              (context) => unawaited(openBill(context, b.id)),
              about: '${b.invoiceType.label} · ${DateHelpers.shortDate.format(b.invoiceDate)}',
              side: ctrl.privacyMode ? '••••' : b.grandTotal.format(),
            ),
        ],
      ),
      (
        'Entries',
        [
          for (final e in found.entries)
            _Hit(
              LucideIcons.notebookText,
              e.partyName ?? (e.narration.isEmpty ? e.category : e.narration),
              (context) => unawaited(openEntry(context, e)),
              about: [
                e.voucherType.label,
                DateHelpers.shortDate.format(e.entryDate),
                e.voucherNo,
                if (e.partyName != null) e.narration,
              ].where((t) => t.isNotEmpty).join(' · '),
              side: ctrl.privacyMode ? '••••' : e.amount.format(),
            ),
        ],
      ),
      ('Items', [for (final s in found.items) item(s)]),
      ('Do or open', [for (final a in does.take(8)) command(a)]),
    ].where((g) => g.$2.isNotEmpty).toList();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final groups = _groups(ctrl);
    final hits = [for (final (_, list) in groups) ...list];
    final marked = hits.isEmpty ? 0 : _marked.clamp(0, hits.length - 1);
    final showsMark = !context.isMobile;
    void run() {
      // Enter right after typing: search first, then take the best.
      if (_text.text.trim() != _asked) {
        _search();
        final now = [for (final (_, list) in _groups(ctrl)) ...list];
        if (now.isNotEmpty) Navigator.of(context).pop(now.first.run);
      } else if (hits.isNotEmpty) {
        Navigator.of(context).pop(hits[marked].run);
      }
    }

    var n = 0;
    final list = ListView(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (hits.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              'Nothing found. Try part of a name, a phone number, a bill number, a word from a note, or an amount such as 4500.',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.inkSecondary, height: 1.5),
            ),
          ),
        for (final (title, list) in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
            child: Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.inkSecondary)),
          ),
          for (final h in list) _row(h, n++ == marked && showsMark),
        ],
      ],
    );

    return KeyBindings(
      keys: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _mark(1, hits.length),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _mark(-1, hits.length),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
      },
      child: Scaffold(
        backgroundColor: c.surface,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: _changed,
                  onSubmitted: (_) => run(),
                  decoration: InputDecoration(
                    hintText: 'Name, bill number, note, amount, or what to do',
                    prefixIcon: const Icon(LucideIcons.search, size: 18),
                    suffixIcon: IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(LucideIcons.x, size: 18),
                    ),
                  ),
                ),
              ),
              Divider(height: 1, color: c.border),
              Expanded(child: list),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(_Hit h, bool marked) {
    final c = context.colors;
    return Material(
      key: marked ? _markedKey : null,
      color: marked ? c.brandSoft : Colors.transparent,
      child: ListTile(
        dense: true,
        minTileHeight: 48,
        leading: Icon(h.icon, size: 18, color: c.brand),
        title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5)),
        subtitle: h.about.isEmpty ? null : Text(h.about, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: h.side.isNotEmpty
            ? Text(h.side, style: SmrtTheme.numeric(size: 13, color: h.sideColor ?? c.inkPrimary))
            : h.keys != null && !context.isMobile
                ? KeyCap(h.keys!.label(Theme.of(context).platform))
                : null,
        onTap: () => Navigator.of(context).pop(h.run),
      ),
    );
  }
}
