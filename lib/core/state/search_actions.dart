part of 'ledger_controller.dart';

/// What was found for some words. Each list holds the best few.
class Found {
  final List<PartySummary> parties;
  final List<ItemStock> items;
  final List<Invoice> bills;
  final List<LedgerEntry> entries;
  const Found({this.parties = const [], this.items = const [], this.bills = const [], this.entries = const []});

  bool get isEmpty => parties.isEmpty && items.isEmpty && bills.isEmpty && entries.isEmpty;
}

extension SearchActions on LedgerController {
  static const _most = 8;

  /// Everything this profile may see that holds all words of [text].
  Found find(String text) {
    final db = _reader(const Access());
    final words = text.trim().toLowerCase();
    if (db == null || words.isEmpty) return const Found();
    final limit = activePermissions.isLimited ? null : _most;
    final byNote = words.length < 3 ? const <String>{} : db.searchPartyNotes(words);
    // Names that begin with the words come first.
    List<T> best<T>(Iterable<T> all, String Function(T) name) {
      final list = all.toList();
      final first = [for (final x in list) if (name(x).toLowerCase().startsWith(words)) x];
      return [...first, ...list.where((x) => !first.contains(x))].take(_most).toList();
    }

    return Found(
      parties: best([for (final s in parties) if (s.party.matches(words) || byNote.contains(s.party.id)) s], (s) => s.party.name),
      items: best([for (final s in items) if (s.item.matches(words)) s], (s) => s.item.name),
      // One letter is in nearly every entry.
      bills: words.length < 2 ? const [] : db.visibleBills(db.searchBills(words, limit: limit)).take(_most).toList(),
      entries: words.length < 2 ? const [] : db.visibleEntries(db.searchEntries(words, limit: limit)).take(_most).toList(),
    );
  }

  List<String> get favourites => _favouritesCache ??= _reader(const Access())?.getFavourites() ?? const [];

  bool isFavourite(String key) => favourites.contains(key);

  Future<void> setFavourite(String key, bool isOn) =>
      _commitMutation((_) => const Access(), (db) => db.setFavourite(key, isOn));

  /// What was opened last, newest first. Kept in memory only, and forgotten when the file is locked.
  List<String> get recents => List.unmodifiable(_recents);

  void noteOpenedRecord(String key) {
    _recents
      ..remove(key)
      ..insert(0, key);
    if (_recents.length > 10) _recents.removeLast();
  }
}
