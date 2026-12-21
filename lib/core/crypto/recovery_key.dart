import 'dart:math';

/// Generates and normalizes a 24-word printable Recovery Key (192 bits of entropy)
/// used as a second Argon2id key-wrapping slot on `.smrtledg` v2 vaults (§3.3).
class VaultRecoveryKey {
  /// Curated 256-word unambiguous English wordlist (each word encodes 8 bits).
  static const List<String> _words = [
    'acorn', 'actor', 'adapt', 'adobe', 'agent', 'agile', 'agree', 'ahead',
    'amber', 'ample', 'anchor', 'angel', 'angle', 'apple', 'apron', 'arena',
    'arrow', 'aspen', 'atlas', 'attic', 'audio', 'audit', 'avert', 'award',
    'badge', 'baker', 'bamboo', 'banjo', 'barge', 'basil', 'basin', 'batch',
    'beacon', 'beaver', 'began', 'berry', 'bevel', 'birch', 'bison', 'blade',
    'blank', 'blaze', 'blend', 'bliss', 'block', 'bloom', 'board', 'bonus',
    'booth', 'bound', 'brace', 'brass', 'brave', 'bread', 'brick', 'brief',
    'brisk', 'broad', 'brook', 'brush', 'build', 'cabin', 'cable', 'cacao',
    'cadet', 'camel', 'canal', 'candy', 'canoe', 'canyon', 'caper', 'cargo',
    'carve', 'cedar', 'chain', 'chair', 'chalk', 'champ', 'charm', 'chart',
    'chase', 'check', 'chess', 'chief', 'chime', 'chord', 'cider', 'cigar',
    'civic', 'claim', 'clamp', 'clash', 'clasp', 'clean', 'clear', 'clerk',
    'cliff', 'climb', 'clock', 'cloth', 'cloud', 'clover', 'coach', 'coast',
    'cobra', 'cocoa', 'comet', 'coral', 'couch', 'count', 'court', 'cover',
    'craft', 'crane', 'crate', 'creek', 'crest', 'crisp', 'crown', 'crush',
    'crust', 'cubic', 'cumin', 'cupid', 'curry', 'curve', 'cycle', 'daisy',
    'dance', 'datum', 'dealt', 'debit', 'decoy', 'delta', 'denim', 'depot',
    'derby', 'digit', 'diner', 'diode', 'diver', 'dodge', 'donor', 'draft',
    'drape', 'drawn', 'dream', 'drift', 'drill', 'drink', 'drive', 'drone',
    'dunes', 'eager', 'eagle', 'early', 'earth', 'easel', 'ebony', 'edger',
    'eight', 'elbow', 'elder', 'elite', 'ember', 'empty', 'enact', 'endow',
    'entry', 'envoy', 'epoch', 'equal', 'equip', 'ergo', 'essay', 'ether',
    'evade', 'event', 'every', 'exact', 'exalt', 'excel', 'exert', 'exile',
    'fable', 'facet', 'faith', 'famed', 'fancy', 'feast', 'fence', 'ferry',
    'fetch', 'fiber', 'field', 'fiery', 'fifth', 'fifty', 'figma', 'finer',
    'first', 'fixed', 'fjord', 'flame', 'flank', 'flare', 'flash', 'flask',
    'fleet', 'flesh', 'flint', 'float', 'flock', 'flood', 'floor', 'flora',
    'floss', 'flour', 'fluid', 'fluke', 'flute', 'focal', 'focus', 'foggy',
    'folio', 'force', 'forge', 'forma', 'forth', 'forum', 'found', 'foyer',
    'frame', 'frank', 'fresh', 'front', 'frost', 'fruit', 'fudge', 'fungi',
    'gavel', 'gecko', 'genre', 'giant', 'giddy', 'given', 'glade', 'gland',
    'glare', 'glass', 'gleam', 'glide', 'glint', 'globe', 'gloom', 'glory',
  ];

  static final Random _rng = Random.secure();

  /// Generates a fresh 24-word recovery phrase (192 bits CSPRNG entropy).
  static String generatePhrase() {
    assert(_words.length == 256);
    final chosen = List<String>.generate(
      24,
      (_) => _words[_rng.nextInt(_words.length)],
    );
    return chosen.join(' ');
  }

  /// Normalizes user input (lowercase, single spaces) before KDF derivation.
  static String normalize(String input) {
    return input
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s,\-]+'), ' ');
  }

  static bool looksValid(String input) {
    final parts = normalize(input).split(' ').where((w) => w.isNotEmpty).toList();
    return parts.length >= 12;
  }
}
