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

  test('automatic glass tier survives restart and is reset by an appearance choice', () async {
    final factory = newDatabaseFactoryMemory();
    final db = await factory.openDatabase('glass.db');
    final first = await NotesStore.open(db);
    expect(await first.adaptiveGlassFrosted(), isNull);
    await first.setAdaptiveGlassFrosted(true);
    expect(await first.metaEntries('pref.'), isEmpty);
    await db.close();

    final reopenedDb = await factory.openDatabase('glass.db');
    addTearDown(reopenedDb.close);
    final reopened = await NotesStore.open(reopenedDb);
    expect(await reopened.adaptiveGlassFrosted(), isTrue);
    expect((await reopened.watchDisplayPreferences().first).adaptiveGlassFrosted, isTrue);
    expect(await reopened.reduceTransparency(), isFalse);
    await reopened.setGlassStyle(GlassStylePref.glass);
    expect(await reopened.adaptiveGlassFrosted(), isNull);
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
  test('custom accent survives reopening and a preset replaces it', () async {
    final factory = newDatabaseFactoryMemory();
    final db = await factory.openDatabase('custom.db');
    final first = await NotesStore.open(db);
    await first.setCustomAccent(0x026ca3);
    await db.close();
    final reopened = await NotesStore.open(await factory.openDatabase('custom.db'));
    expect((await reopened.watchAccent().first as CustomAccent).rgb, 0x026ca3);
    await reopened.setAccent(AccentPreset.red);
    expect(await reopened.watchAccent().first, AccentPreset.red);
  });

  test('seven global sizes apply to Default and respect per-note overrides', () async {
    expect(await store.watchFontStep().first, defaultFontStep);
    for (var i = 0; i < 7; i++) {
      await store.setFontStep(i);
      final step = await store.watchFontStep().first;
      expect(effectiveNoteScale(NoteTextSize.standard, step), noteFontScales[i]);
      expect(effectiveNoteScale(NoteTextSize.large, step), 1.15);
      expect(effectiveNoteScale(NoteTextSize.small, step), .9);
    }
    await store.setFontStep(99);
    expect(await store.watchFontStep().first, 6);
  });
}
