import 'dart:io';
import 'dart:typed_data';

import 'package:raynotes/typo/typo_checker.dart';
import 'package:raynotes/typo/typo_model.dart';

/// The shipped checker, read from disk because tests run as a phone and the
/// files are web-only assets.
TypoChecker readTypoChecker() {
  List<String> lines(String name) => File('assets/typo/$name.txt').readAsLinesSync();
  final weights = File('assets/typo/tinyfix.bin').readAsBytesSync();
  return TypoChecker(
    TypoModel.parse(ByteData.sublistView(weights)),
    lines('vocabulary'),
    lines('mixups'),
  );
}

/// Inputs and outputs of the published model, from onnxruntime.
const onnxScores = [
  (
    left: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 41, 987, 11, 1464],
    right: [0, 0, 1961, 5],
    candidates: [282, 35],
    scores: [3.7, 13.07],
  ),
  (
    left: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3],
    right: [20, 278, 11, 14],
    candidates: [40, 81, 794],
    scores: [-2.06, 6.5, -5.09],
  ),
  (
    left: [5, 97, 1522, 59, 11, 3632, 1984, 8, 11, 251, 2844, 8, 28, 7167, 208, 791],
    right: [0, 61, 433, 5],
    candidates: [131, 96, 67, 5],
    scores: [7.51, 12.83, 6.98, 2.53],
  ),
];
