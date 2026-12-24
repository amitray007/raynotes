import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/typo/typo_checker.dart';
import 'package:raynotes/typo/typo_model.dart';

import '../support/typo_checker.dart';

final _word = RegExp(r"[A-Za-z]+(?:['’][A-Za-z]+)*");

/// Checks every word of [text] and applies nothing.
Future<List<String>> _changes(TypoChecker checker, String text) async => [
  for (final word in _word.allMatches(text))
    if (await checker.check(text, word.start, word.end) case final fix?)
      '${fix.original}>${fix.replacement}',
];

void main() {
  final checker = readTypoChecker();

  test('scores match the published ONNX model', () async {
    final model = TypoModel.parse(
      ByteData.sublistView(File('assets/typo/tinyfix.bin').readAsBytesSync()),
    );
    // Scores from onnxruntime on wrong-word.onnx. It rounds its inputs to 8
    // bits, so the two agree closely rather than exactly.
    for (final (:left, :right, :candidates, :scores) in onnxScores) {
      final actual = await model.score(left: left, right: right, candidates: candidates);
      for (final (index, score) in scores.indexed) {
        expect(actual[index], closeTo(score, 0.35));
      }
    }
  });

  test('fixes real words typed in place of others', () async {
    for (final (text, change) in [
      ('I got a letter form the bank today', 'form>from'),
      ('Their is a problem with the invoice', 'Their>There'),
      ('I think your right about that', "your>you're"),
      ('just got the agenda too. ill see you in a bit', "ill>I'll"),
      ('The new one is bigger then the old one', 'then>than'),
    ]) {
      expect(await _changes(checker, text), [change], reason: text);
    }
  });

  test('leaves names, capitals, links, code and numbers alone', () async {
    for (final text in [
      'Please fill out the form and return it',
      'I got a letter FORM the bank today',
      'I got a letter Form the bank today',
      'I got a letter https://example.com/form/the bank today',
      'I got a letter form@the.bank today',
      'I got a letter `form the bank` today',
      'I got a letter form_the bank today',
      'I got a letter form2 the bank today',
      'I got a letter #form the bank today',
      'I got a letter form-the bank today',
    ]) {
      expect(await _changes(checker, text), isEmpty, reason: text);
    }
  });

  test('leaves text in other languages alone', () async {
    for (final text in [
      'main ghar ja raha hu to phir milte hai',
      'sale me se kuch lena hai kya',
      'die Form ist fort und der Hut hat ein Loch',
      'मुझे form the bank चाहिए',
      'été form the bank à côté',
    ]) {
      expect(await _changes(checker, text), isEmpty, reason: text);
    }
  });

  for (final name in ['clean_english', 'clean_hinglish', 'technical']) {
    test('changes nothing in $name.txt', () async {
      final lines = File('tool/typo_eval/$name.txt').readAsLinesSync();
      for (final line in lines.where((line) => !line.startsWith('#'))) {
        expect(await _changes(checker, line), isEmpty, reason: line);
      }
    });
  }
}
