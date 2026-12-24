import 'dart:convert';

import 'package:flutter/services.dart';

import 'typo_checker.dart';
import 'typo_model.dart';

const _folder = 'assets/typo';

Future<TypoChecker>? _checker;

/// The checker, loaded once and kept while the app runs. A failed load is
/// tried again the next time a note asks.
Future<TypoChecker> loadTypoChecker() async {
  final loading = _checker ??= _load();
  try {
    return await loading;
  } catch (_) {
    _checker = null;
    rethrow;
  }
}

Future<TypoChecker> _load() async {
  final (weights, vocabulary, mixups) = await (
    rootBundle.load('$_folder/tinyfix.bin'),
    rootBundle.loadString('$_folder/vocabulary.txt', cache: false),
    rootBundle.loadString('$_folder/mixups.txt', cache: false),
  ).wait;
  // On the web these bytes belong to JavaScript, and Wasm reads them slowly.
  final bytes = Uint8List.fromList(Uint8List.sublistView(weights));
  return TypoChecker(
    TypoModel.parse(ByteData.sublistView(bytes)),
    const LineSplitter().convert(vocabulary),
    const LineSplitter().convert(mixups),
  );
}
