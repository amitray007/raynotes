// Replays text as typing through the shipped checker and prints every change.
// usage: dart run tool/typo_eval/eval.dart <file>...
// A [[typed|meant]] mark is a typo to find; every other change is printed for
// a person to judge. Files are text lines or a JSON list of strings.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:raynotes/typo/typo_checker.dart';
import 'package:raynotes/typo/typo_model.dart';

final _word = RegExp(r"[A-Za-z]+(?:['’][A-Za-z]+)*");
final _mark = RegExp(r'\[\[([^|\]]+)\|([^\]]+)\]\]');

Future<void> main(List<String> args) async {
  const assets = 'assets/typo';
  final checker = TypoChecker(
    TypoModel.parse(ByteData.sublistView(File('$assets/tinyfix.bin').readAsBytesSync())),
    File('$assets/vocabulary.txt').readAsLinesSync(),
    File('$assets/mixups.txt').readAsLinesSync(),
  );
  for (final path in args) {
    final report = StringBuffer();
    var words = 0, typos = 0, right = 0, other = 0;
    var previous = '';
    final clock = Stopwatch()..start();
    for (final marked in _lines(path)) {
      final meant = <int, String>{};
      var shift = 0;
      for (final m in _mark.allMatches(marked)) {
        meant[m.start - shift] = m[2]!;
        shift += m[0]!.length - m[1]!.length;
      }
      final line = marked.replaceAllMapped(_mark, (m) => m[1]!);
      final lead = previous.isEmpty ? '' : '$previous\n';
      final found = _word.allMatches(line).toList();
      words += found.length;
      typos += meant.length;
      for (final (i, m) in found.indexed) {
        final seen = i + 2 < found.length ? found[i + 2].end + 1 : line.length;
        final text = lead + line.substring(0, seen.clamp(0, line.length));
        final fix = await checker.check(text, lead.length + m.start, lead.length + m.end);
        final want = meant[m.start];
        if (fix != null && fix.replacement == want) {
          right++;
        } else if (fix != null) {
          other++;
          report.writeln('  ${fix.original} -> ${fix.replacement} | $line');
        } else if (want != null) {
          report.writeln('  missed ${m[0]} -> $want');
        }
      }
      previous = line;
    }
    print(
      '${path.split('/').last}: $words words, $right/$typos typos fixed, $other other changes, '
      '${(clock.elapsedMicroseconds / 1000 / words).toStringAsFixed(2)} ms per word\n$report',
    );
  }
}

Iterable<String> _lines(String path) {
  final raw = File(path).readAsStringSync();
  if (path.endsWith('.json')) return (jsonDecode(raw) as List).cast<String>();
  return const LineSplitter()
      .convert(raw)
      .where((line) => line.isNotEmpty && !line.startsWith('#'));
}
