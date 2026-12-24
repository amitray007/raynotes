import 'dart:math' as math;

import 'typo_model.dart';

/// A word worth replacing, as offsets in the checked text.
typedef TypoFix = ({int start, int end, String original, String replacement});

/// Finds real words typed in place of other real words, such as "form" for
/// "from". Ported from the tinyfix package (MIT, Caleb Fahlgren), with extra
/// rules for notes: see [_readsAsEnglish] and [_bar].
class TypoChecker {
  TypoChecker(this._model, List<String> vocabulary, List<String> confusions)
    : _vocabulary = vocabulary {
    for (final (id, word) in vocabulary.indexed) {
      _ids[word] = id;
    }
    for (final line in confusions) {
      final ids = [for (final word in line.split(' ')) ?_ids[word]];
      if (ids.length > 1) _mixups[ids.first] = ids.sublist(1);
    }
  }

  final TypoModel _model;
  final List<String> _vocabulary;
  final _ids = <String, int>{};
  final _mixups = <int, List<int>>{};
  final _nearby = <int, List<int>>{};

  static const _unknown = 1;
  static const _number = 2;
  static const _start = 3;
  static const _name = 4;
  static const _specials = 5;
  static const _maxOptions = 8;

  /// Checks the word at [start]..[end] against the words on both sides of it.
  Future<TypoFix?> check(String text, int start, int end, {Future<void> Function()? pause}) async {
    final word = text.substring(start, end);
    if (!_isProse(text, start, end)) return null;
    final typed = _ids[_plain(word)];
    if (typed == null || typed < _specials) return null;
    final before = text.substring(math.max(0, start - 600), start);
    final startsSentence = _sentenceStart.hasMatch(before);
    final options = _optionsFor(word, typed, startsSentence);
    if (options.isEmpty) return null;

    final wordsBefore = _tokens(before, startsSentence: true);
    final lineEnd = text.indexOf('\n', end);
    final after = _tokens(
      text.substring(end, math.min(lineEnd < 0 ? text.length : lineEnd, end + 200)),
      startsSentence: false,
    );
    final nearBefore = wordsBefore.sublist(math.max(0, wordsBefore.length - TypoModel.leftWindow));
    final nearAfter = after.take(TypoModel.rightWindow).toList();
    if (!_readsAsEnglish([...nearBefore, ...nearAfter])) return null;

    final left = [if (wordsBefore.length < TypoModel.leftWindow) _start, ...nearBefore.map(_id)];
    final scores = await _model.score(
      left: [...List.filled(TypoModel.leftWindow - left.length, 0), ...left],
      right: [
        ...List.filled(TypoModel.rightWindow - nearAfter.length, 0),
        ...nearAfter.reversed.map(_id),
      ],
      candidates: [typed, ...options],
      pause: pause,
    );
    final best = _best(typed, options, scores);
    final wordsAfter = nearAfter.where(_word.hasMatch).length;
    if (best.value < _bar(typed, best.id, wordsAfter)) return null;
    return (
      start: start,
      end: end,
      original: word,
      replacement: _matchCase(word, _vocabulary[best.id]),
    );
  }

  /// The option that beats the typed word by the most, after unlikely slips
  /// of the fingers count against it.
  ({int id, double value}) _best(int typed, List<int> options, List<double> scores) {
    final mixups = _mixups[typed] ?? const [];
    final word = _vocabulary[typed];
    var best = (id: options.first, value: double.negativeInfinity);
    for (final (index, id) in options.indexed) {
      final cost = typoCost(word, _vocabulary[id]);
      var value = scores[index + 1] - scores[0];
      if (mixups.contains(id)) {
        value += 1 - 1.5 * math.min(cost, 1.5);
      } else {
        value -= 1.5 * cost;
        if (options.any(mixups.contains)) value -= 1;
        if (differsOnlyInEnding(word, _vocabulary[id])) value -= 1;
      }
      if (value > best.value) best = (id: id, value: value);
    }
    return best;
  }

  /// How clearly a replacement must win. A missing apostrophe is safe to
  /// restore. A guessed slip ("bed" for "be") needs the most proof, and two
  /// words after it to read. Tuned on the dev text in `tool/typo_eval`.
  double _bar(int typed, int id, int wordsAfter) {
    if (_vocabulary[id].replaceAll("'", '') == _vocabulary[typed]) return 3;
    if (_mixups[typed]?.contains(id) ?? false) return wordsAfter < 1 ? double.infinity : 3.5;
    return wordsAfter < 2 ? double.infinity : 5;
  }

  /// The model knows English only. Hindi in Latin letters is full of words it
  /// would "correct", so one Hindi word or three unknown words end the check.
  bool _readsAsEnglish(List<String> around) =>
      !around.any(_hindi.contains) &&
      around.where((token) => _id(token) == _unknown && _letter.hasMatch(token)).length <= 2;

  List<int> _optionsFor(String word, int typed, bool startsSentence) {
    if (word.length > 1 && word == word.toUpperCase()) return const [];
    if (word.substring(1).contains(_capital)) return const [];
    if (word.startsWith(_capital) && !startsSentence) return const [];
    final mixups = _mixups[typed] ?? const <int>[];
    // Short words and contractions have too many neighbors to guess between.
    if (word.length < 3 || !_letters.hasMatch(word)) return mixups;
    return _nearby[typed] ??= {...mixups, ..._oneEditAway(typed)}.take(_maxOptions).toList();
  }

  Iterable<int> _oneEditAway(int typed) sync* {
    final word = _vocabulary[typed];
    for (var id = _specials; id < _vocabulary.length; id++) {
      final other = _vocabulary[id];
      if (id == typed || other.length < 2 || (other.length - word.length).abs() > 1) continue;
      if (_isOneEdit(word, other) && _word.hasMatch(other)) yield id;
    }
  }

  int _id(String token) {
    if (token == '<name>') return _name;
    if (token.startsWith(_digit)) return _number;
    return _ids[token] ?? _unknown;
  }

  /// Lowercased tokens. A capitalized word inside a sentence reads as a name,
  /// and a line break ends a sentence.
  static List<String> _tokens(String text, {required bool startsSentence}) {
    final tokens = <String>[];
    for (final match in _token.allMatches(text.replaceAll('’', "'"))) {
      final raw = match[0]!;
      if (raw == '\n') {
        if (tokens.isNotEmpty && !_openers.contains(tokens.last)) tokens.add('.');
        continue;
      }
      final opens = tokens.isEmpty ? startsSentence : _openers.contains(tokens.last);
      final pronoun = raw == 'I' || raw.startsWith("I'");
      tokens.add(raw.startsWith(_capital) && !opens && !pronoun ? '<name>' : raw.toLowerCase());
    }
    return tokens;
  }

  static bool _isProse(String text, int start, int end) {
    var from = start;
    while (from > 0 && !_space.hasMatch(text[from - 1])) {
      from--;
    }
    var to = end;
    while (to < text.length && !_space.hasMatch(text[to])) {
      to++;
    }
    return !_notProse.hasMatch(text.substring(from, to));
  }

  static String _matchCase(String typed, String word) =>
      typed.startsWith(_capital) || word.startsWith("i'")
      ? word[0].toUpperCase() + word.substring(1)
      : word;

  static String _plain(String word) => word.replaceAll('’', "'").toLowerCase();

  static const _openers = {'.', '!', '?', ':', '"'};
  static final _token = RegExp(r"[A-Za-z]+(?:'[A-Za-z]+)?|\d+(?:[.,]\d+)*|\n|[^\s\w]");
  static final _word = RegExp(r"^[a-z]+(?:'[a-z]+)?$");
  static final _letter = RegExp(r'^\p{L}', unicode: true);
  static final _letters = RegExp(r'^[A-Za-z]+$');
  static final _capital = RegExp('[A-Z]');
  static final _digit = RegExp(r'\d');
  static final _space = RegExp(r'\s');
  static final _notProse = RegExp(r'[@/\\_#\d`=<>{}\[\]|~&+*$%^-]|\.\w|\w\(|:\w');
  static final _sentenceStart = RegExp(r'(^|[.!?:\n]\s*|^\s*[-*•]\s+)$');
}

/// Common Hindi words in Latin letters that are not also English words.
const _hindi = {
  'hai',
  'hain',
  'hu',
  'hoon',
  'hun',
  'nahi',
  'nahin',
  'nai',
  'kya',
  'kyu',
  'kyun',
  'ka',
  'ki',
  'ke',
  'ko',
  'kar',
  'karo',
  'karna',
  'karne',
  'karke',
  'karta',
  'karte',
  'karti',
  'aur',
  'ye',
  'yeh',
  'wo',
  'woh',
  'mein',
  'mai',
  'hum',
  'tum',
  'aap',
  'mera',
  'meri',
  'mere',
  'tera',
  'teri',
  'apna',
  'apne',
  'apni',
  'raha',
  'rahi',
  'rahe',
  'gaya',
  'gayi',
  'gaye',
  'tha',
  'thi',
  'bhi',
  'abhi',
  'kal',
  'aaj',
  'phir',
  'toh',
  'koi',
  'kuch',
  'sab',
  'bahut',
  'bohot',
  'accha',
  'acha',
  'theek',
  'thik',
  'yaar',
  'bhai',
  'lekin',
  'agar',
  'kab',
  'kahan',
  'yahan',
  'wahan',
  'kaise',
  'kitna',
  'kaun',
  'kyunki',
  'wala',
  'wali',
  'wale',
  'liye',
  'baad',
  'pehle',
  'jana',
  'dena',
  'lena',
  'hona',
  'hota',
  'hoti',
  'hote',
  'chahiye',
  'mujhe',
  'usko',
  'isko',
  'uska',
  'iska',
  'saath',
  'matlab',
  'haan',
  'ji',
  'se',
  'ne',
  'hue',
  'hua',
  'hui',
  'ek',
  'bola',
  'bolo',
  'kaam',
  'ghar',
  'jab',
  'jaise',
  'aise',
  'isme',
  'unka',
  'unke',
  'uske',
  'iske',
  'sahi',
  'magar',
};

/// True for pairs like "services" and "service".
bool differsOnlyInEnding(String first, String second) {
  const endings = {'', 's', 'es', 'd', 'ed', 'ing', 'r', 'er', 'ly'};
  var shared = 0;
  while (shared < math.min(first.length, second.length) && first[shared] == second[shared]) {
    shared++;
  }
  for (var stem = shared; stem >= 3; stem--) {
    if (endings.contains(first.substring(stem)) && endings.contains(second.substring(stem))) {
      return true;
    }
  }
  return false;
}

/// One letter added, dropped, changed, or swapped with the next one.
bool _isOneEdit(String a, String b) {
  if (a.length > b.length) return _isOneEdit(b, a);
  var i = 0;
  while (i < a.length && a.codeUnitAt(i) == b.codeUnitAt(i)) {
    i++;
  }
  if (a.length < b.length) return a.substring(i) == b.substring(i + 1);
  if (i == a.length) return false;
  if (a.substring(i + 1) == b.substring(i + 1)) return true;
  return i + 1 < a.length &&
      a[i] == b[i + 1] &&
      a[i + 1] == b[i] &&
      a.substring(i + 2) == b.substring(i + 2);
}

const _keyRows = ['qwertyuiop', 'asdfghjkl', 'zxcvbnm'];

bool _nearKeys(String a, String b) {
  for (var row = 0; row < _keyRows.length; row++) {
    final column = _keyRows[row].indexOf(a);
    if (column < 0) continue;
    for (final (otherRow, shift) in [
      (row, -1),
      (row, 1),
      (row - 1, 0),
      (row - 1, 1),
      (row + 1, -1),
      (row + 1, 0),
    ]) {
      final at = column + shift;
      if (otherRow < 0 || otherRow >= _keyRows.length || at < 0) continue;
      if (at < _keyRows[otherRow].length && _keyRows[otherRow][at] == b) return true;
    }
  }
  return false;
}

/// Edit distance weighted by how easily a finger makes each slip.
double typoCost(String typed, String meant) {
  const doubled = 1.2, swapped = 1.2, nearKey = 1.6, extraNear = 1.8, vowel = 2.0;
  const missed = 2.4, extra = 3.0, wrong = 3.4, firstLetter = 1.5;
  const vowels = 'aeiou';
  String? at(String word, int i) => i < 0 || i >= word.length ? null : word[i];
  bool near(String a, String? b) => b != null && _nearKeys(a, b);
  double extraCost(int i) {
    final key = typed[i];
    if (key == at(typed, i - 1) || key == at(typed, i + 1)) return doubled;
    return near(key, at(typed, i - 1)) || near(key, at(typed, i + 1)) ? extraNear : extra;
  }

  double missedCost(int i) => meant[i] == at(meant, i - 1) ? doubled : missed;
  double replaceCost(String a, String b) => _nearKeys(a, b)
      ? nearKey
      : vowels.contains(a) && vowels.contains(b)
      ? vowel
      : wrong;
  double first(int i) => i == 0 ? firstLetter : 0;

  final table = List.generate(typed.length + 1, (_) => List.filled(meant.length + 1, 0.0));
  for (var i = 1; i <= typed.length; i++) {
    table[i][0] = table[i - 1][0] + extraCost(i - 1) + first(i - 1);
  }
  for (var j = 1; j <= meant.length; j++) {
    table[0][j] = table[0][j - 1] + missedCost(j - 1) + first(j - 1);
  }
  for (var i = 1; i <= typed.length; i++) {
    for (var j = 1; j <= meant.length; j++) {
      final a = typed[i - 1], b = meant[j - 1];
      final start = first(math.min(i, j) - 1);
      var best = math.min(
        math.min(
          table[i - 1][j] + extraCost(i - 1) + start,
          table[i][j - 1] + missedCost(j - 1) + start,
        ),
        table[i - 1][j - 1] + (a == b ? 0 : replaceCost(a, b) + start),
      );
      if (i > 1 && j > 1 && a == meant[j - 2] && typed[i - 2] == b) {
        best = math.min(best, table[i - 2][j - 2] + swapped);
      }
      table[i][j] = best;
    }
  }
  return table[typed.length][meant.length];
}
