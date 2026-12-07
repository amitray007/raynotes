import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  late NotesStore store;

  setUp(() async {
    store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('prefs.db'));
  });

  test('glass style defaults to glass and round-trips', () async {
    expect(await store.glassStyle(), GlassStylePref.glass);
    await store.setGlassStyle(GlassStylePref.classic);
    expect(await store.glassStyle(), GlassStylePref.classic);
  });

  test('watching the glass style emits each change', () async {
    final seen = store.watchGlassStyle().take(2).toList();
    await store.setGlassStyle(GlassStylePref.classic);
    expect(await seen, [GlassStylePref.glass, GlassStylePref.classic]);
  });

  test('reduce transparency defaults to off and round-trips', () async {
    expect(await store.reduceTransparency(), isFalse);
    await store.setReduceTransparency(true);
    expect(await store.reduceTransparency(), isTrue);
  });
}
