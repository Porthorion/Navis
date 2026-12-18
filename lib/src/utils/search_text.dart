/// Text normalization shared by the local search index and search queries.
///
/// Lowercases, folds common Latin diacritics and Arabic letter variants,
/// removes combining marks, and collapses every run of non-letter,
/// non-number characters to one space. Letters and numbers from every script
/// are kept, so Arabic, CJK, and accented titles remain searchable.
String normalizeSearchText(String value) {
  if (value.isEmpty) return '';
  return foldSearchLetters(value.toLowerCase())
      .replaceAll(_separators, ' ')
      .trim();
}

/// [query] trimmed, or '' when it has nothing searchable (empty or only
/// punctuation), so such a query counts as no filter everywhere.
String effectiveFilterQuery(String query) {
  final trimmed = query.trim();
  return normalizeSearchText(trimmed).isEmpty ? '' : trimmed;
}

/// Whether any of [fields] contains [normalizedQuery], an already
/// [normalizeSearchText]ed query (normalize once, then test every row). The
/// shared match for in-page list filters, so "beyonce" finds "Beyoncé".
bool searchTextMatches(String normalizedQuery, Iterable<String?> fields) {
  for (final field in fields) {
    if (field != null && normalizeSearchText(field).contains(normalizedQuery)) {
      return true;
    }
  }
  return false;
}

/// Folds common Latin diacritics (é → e, ß → ss) and Arabic letter variants
/// in lowercased [value], and removes combining marks and the Arabic tatweel.
/// Every other character is kept.
String foldSearchLetters(String value) {
  final buffer = StringBuffer();
  for (final rune in foldKanaWidthAndVoicing(value).runes) {
    final folded = _foldedRunes[rune];
    if (folded != null) {
      buffer.write(folded);
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString().replaceAll(_removedMarks, '');
}

/// Separator between the normalized title, artist, and album stored in the
/// song search index. Normalized text never contains it.
const String songSearchFieldSeparator = '|';

/// The stored search text for a song: its normalized title, artist, and album
/// joined by [songSearchFieldSeparator].
String buildSongSearchText({
  required String title,
  String? artistName,
  String? albumName,
}) {
  return <String>[
    normalizeSearchText(title),
    normalizeSearchText(artistName ?? ''),
    normalizeSearchText(albumName ?? ''),
  ].join(songSearchFieldSeparator);
}

/// A GLOB pattern matching any text that contains [token]'s characters in
/// order. Every ranked match (exact, prefix, substring, token, or fuzzy
/// subsequence) satisfies it, so it is a safe SQL prefilter.
String songSearchSubsequenceGlob(String token) {
  final buffer = StringBuffer('*');
  for (final rune in token.runes) {
    final char = String.fromCharCode(rune);
    // Normalized tokens contain only letters and numbers; escape GLOB
    // metacharacters defensively anyway.
    buffer.write(switch (char) {
      '*' || '?' || '[' => '[$char]',
      _ => char,
    });
    buffer.write('*');
  }
  return buffer.toString();
}

/// Rank of [field] for a normalized [query] (and its [tokens]), lower is
/// better; null when it does not match. Exact < prefix < contains < all
/// tokens < fuzzy subsequence (queries of 3+ characters) < fuzzy per token.
int? searchFieldScore(String field, String query, List<String> tokens) {
  if (field.isEmpty) return null;
  if (field == query) return 0;
  if (field.startsWith(query)) return 10;

  final containsIndex = field.indexOf(query);
  if (containsIndex >= 0) return 20 + containsIndex.clamp(0, 20);

  if (tokens.length > 1 && tokens.every(field.contains)) {
    final firstIndex = field.indexOf(tokens.first).clamp(0, 30);
    return 45 + firstIndex;
  }

  final fuzzyScore = _fuzzySubsequenceScore(field, query);
  if (fuzzyScore != null) return 80 + fuzzyScore;

  if (tokens.length > 1) {
    var total = 0;
    for (final token in tokens) {
      final tokenScore = _fuzzySubsequenceScore(field, token);
      if (tokenScore == null) return null;
      total += tokenScore;
    }
    return 110 + total;
  }

  return null;
}

int? _fuzzySubsequenceScore(String field, String query) {
  if (query.length < 3 || field.length < query.length) return null;
  var fieldIndex = 0;
  var previousMatch = -1;
  var gapPenalty = 0;

  for (var queryIndex = 0; queryIndex < query.length; queryIndex += 1) {
    final char = query[queryIndex];
    final matchIndex = field.indexOf(char, fieldIndex);
    if (matchIndex < 0) return null;
    if (previousMatch >= 0) {
      gapPenalty += matchIndex - previousMatch - 1;
    } else {
      gapPenalty += matchIndex.clamp(0, 20);
    }
    previousMatch = matchIndex;
    fieldIndex = matchIndex + 1;
  }

  final compactnessLimit = query.length * 3;
  if (gapPenalty > compactnessLimit) return null;
  return gapPenalty;
}

final RegExp _removedMarks = RegExp(r'[\p{M}ـ]', unicode: true);
final RegExp _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

final Map<int, String> _foldedRunes = () {
  const groups = <String, String>{
    'àáâãäåāăąǎ': 'a',
    'æ': 'ae',
    'çćĉċč': 'c',
    'ďđð': 'd',
    'èéêëēĕėęě': 'e',
    'ĝğġģ': 'g',
    'ĥħ': 'h',
    'ìíîïĩīĭįıǐ': 'i',
    'ĳ': 'ij',
    'ĵ': 'j',
    'ķ': 'k',
    'ĺļľŀł': 'l',
    'ñńņňŉ': 'n',
    'òóôõöøōŏőǒ': 'o',
    'œ': 'oe',
    'ŕŗř': 'r',
    'śŝşšș': 's',
    'ß': 'ss',
    'ţťŧț': 't',
    'ùúûüũūŭůűųǔ': 'u',
    'ŵ': 'w',
    'ýÿŷ': 'y',
    'źżž': 'z',
    'þ': 'th',
    // Arabic letter variants commonly typed interchangeably.
    'أإآٱ': 'ا',
    'ى': 'ي',
    'ة': 'ه',
    'ؤ': 'و',
    'ئ': 'ي',
  };
  return <int, String>{
    for (final entry in groups.entries)
      for (final rune in entry.key.runes) rune: entry.value,
  };
}();

/// Folds half-width kana and composes their voiced/semi-voiced marks before
/// [foldSearchLetters] removes combining marks. Other scripts stay unchanged.
String foldKanaWidthAndVoicing(String value) {
  final runes = <int>[];
  for (var rune in value.runes) {
    if (rune >= 0xFF61 && rune <= 0xFF9F) {
      rune = _fullWidthKana.codeUnitAt(rune - 0xFF61);
    }
    if ((rune == 0x3099 || rune == 0x309A) && runes.isNotEmpty) {
      final composed = _voicedKana[String.fromCharCodes([runes.last, rune])];
      if (composed != null) {
        runes[runes.length - 1] = composed;
        continue;
      }
    }
    runes.add(rune);
  }
  return String.fromCharCodes(runes);
}

// Unicode compatibility mapping for U+FF61–U+FF9F, in code-point order.
const _fullWidthKana =
    '。「」、・ヲァィゥェォャュョッーアイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワン゙゚';

// Canonical kana compositions with U+3099/U+309A.
final Map<String, int> _voicedKana = {
  'ゔ': 0x3094,
  'が': 0x304C,
  'ぎ': 0x304E,
  'ぐ': 0x3050,
  'げ': 0x3052,
  'ご': 0x3054,
  'ざ': 0x3056,
  'じ': 0x3058,
  'ず': 0x305A,
  'ぜ': 0x305C,
  'ぞ': 0x305E,
  'だ': 0x3060,
  'ぢ': 0x3062,
  'づ': 0x3065,
  'で': 0x3067,
  'ど': 0x3069,
  'ば': 0x3070,
  'ぱ': 0x3071,
  'び': 0x3073,
  'ぴ': 0x3074,
  'ぶ': 0x3076,
  'ぷ': 0x3077,
  'べ': 0x3079,
  'ぺ': 0x307A,
  'ぼ': 0x307C,
  'ぽ': 0x307D,
  'ゞ': 0x309E,
  'ヴ': 0x30F4,
  'ガ': 0x30AC,
  'ギ': 0x30AE,
  'グ': 0x30B0,
  'ゲ': 0x30B2,
  'ゴ': 0x30B4,
  'ザ': 0x30B6,
  'ジ': 0x30B8,
  'ズ': 0x30BA,
  'ゼ': 0x30BC,
  'ゾ': 0x30BE,
  'ダ': 0x30C0,
  'ヂ': 0x30C2,
  'ヅ': 0x30C5,
  'デ': 0x30C7,
  'ド': 0x30C9,
  'バ': 0x30D0,
  'パ': 0x30D1,
  'ビ': 0x30D3,
  'ピ': 0x30D4,
  'ブ': 0x30D6,
  'プ': 0x30D7,
  'ベ': 0x30D9,
  'ペ': 0x30DA,
  'ボ': 0x30DC,
  'ポ': 0x30DD,
  'ヷ': 0x30F7,
  'ヸ': 0x30F8,
  'ヹ': 0x30F9,
  'ヺ': 0x30FA,
  'ヾ': 0x30FE,
};

/// The most artists a query that is an initials abbreviation adds.
const int kMaxInitialsMatches = 5;

/// Common English words that are never an abbreviation search: "all", "new"
/// or "you" would otherwise list unrelated multi-word artists ("Alice In
/// Chains"). Kept tiny on purpose; real fan terms ("top") stay allowed.
const Set<String> _commonWords = {
  'the', 'and', 'all', 'new', 'you', 'for', 'are', 'but', 'not', 'one', //
  'who', 'her', 'his', 'she', 'him', 'was', 'can', 'out', 'day',
};

/// [query] as an initials abbreviation ("CAS", "rhcp"): one normalized word of
/// 3 to 10 ASCII letters or digits that is not a common English word, else
/// null. Under 3 characters nearly every two-word artist would match ("ac",
/// "bb") and a half-typed word would flicker an unrelated artist in; 3 is the
/// shortest fan abbreviation (CAS).
String? initialsQuery(String query) {
  final normalized = normalizeSearchText(query);
  if (_commonWords.contains(normalized)) return null;
  return RegExp(r'^[a-z0-9]{3,10}$').hasMatch(normalized) ? normalized : null;
}

final RegExp _innerApostrophe = RegExp(
  "(?<=[\\p{L}\\p{N}])['\u2019](?=[\\p{L}\\p{N}])",
  unicode: true,
);

/// The first letters of [name]'s words ("Cigarettes After Sex" is `cas`), as
/// every spelling a fan might type. A leading "the" is skipped ("The Red Hot
/// Chili Peppers" is `rhcp`); "and" and "&" count or not ("Rage Against the
/// Machine" is `ratm`, "Of Monsters and Men" is `omam` and `omm`), so the
/// result has one entry per choice. Apostrophes inside a word vanish ("Sam's"
/// is one word), other punctuation separates ("Guns N' Roses" is `gnr`).
/// Empty for a one-word name and for any name with a word that does not start
/// with an ASCII letter or digit (Arabic, CJK): those have no abbreviation to
/// type, and a partial one would be bogus.
Set<String> artistInitials(String name) {
  final words = normalizeSearchText(
    name
        .toLowerCase()
        .replaceAll('&', ' and ')
        .replaceAll(_innerApostrophe, ''),
  ).split(' ').where((word) => word.isNotEmpty).toList();
  if (words.length > 1 && words.first == 'the') words.removeAt(0);
  // Each entry: the initials so far. "and" forks it (kept or dropped).
  var variants = <String>{''};
  for (final word in words) {
    final first = word.codeUnitAt(0);
    final isAscii =
        (first >= 0x61 && first <= 0x7a) || (first >= 0x30 && first <= 0x39);
    if (!isAscii) return const <String>{};
    final letter = String.fromCharCode(first);
    final kept = {for (final v in variants) '$v$letter'};
    variants = word == 'and' && variants.length < 8
        ? {...variants, ...kept}
        : kept;
  }
  return {
    for (final v in variants)
      if (v.length > 1) v,
  };
}
