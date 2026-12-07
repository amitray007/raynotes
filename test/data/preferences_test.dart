import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/theme/tokens.dart';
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

  test('sort order, checked sort, theme and accent default and round-trip', () async {
    expect(await store.watchSortOrder().first, SortDirection.natural);
    expect(await store.watchCheckedSort().first, CheckedSort.manual);
    expect(await store.watchThemeMode().first, ThemeMode.system);
    expect(await store.watchAccent().first, AccentPreset.yellow);
    await store.setSortOrder(SortDirection.reversed);
    await store.setCheckedSort(CheckedSort.automatic);
    await store.setThemeMode(ThemeMode.dark);
    await store.setAccent(AccentPreset.blue);
    expect(await store.watchSortOrder().first, SortDirection.reversed);
    expect(await store.watchCheckedSort().first, CheckedSort.automatic);
    expect(await store.watchThemeMode().first, ThemeMode.dark);
    expect(await store.watchAccent().first, AccentPreset.blue);
  });
}
