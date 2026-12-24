import 'package:flutter/material.dart' show ThemeMode;

import '../theme/tokens.dart';
import 'models.dart';
import 'app_passcode.dart';
import 'store.dart';

/// The text style a new note starts with ("New Notes Start With" in Notes).
enum NewNoteStyle {
  title('Title', 1),
  heading('Heading', 2),
  subheading('Subheading', 3),
  body('Body', null);

  const NewNoteStyle(this.label, this.headingLevel);

  final String label;
  final int? headingLevel;
}

/// Which Liquid Glass look the app chrome uses.
enum GlassStylePref {
  glass('Glass'),
  classic('Classic');

  const GlassStylePref(this.label);

  final String label;
}

/// How long the app may sit in the background before App Lock asks again.
enum AppLockDelay {
  immediately('Immediately', Duration.zero),
  oneMinute('1 Minute', Duration(minutes: 1)),
  fiveMinutes('5 Minutes', Duration(minutes: 5));

  const AppLockDelay(this.label, this.duration);

  final String label;
  final Duration duration;
}

/// Whether ticking a checklist item moves it below the unticked ones.
enum CheckedSort {
  manual('Manually'),
  automatic('Automatically');

  const CheckedSort(this.label);

  final String label;
}

enum BackupSchedule {
  off('Off', null),
  daily('Daily', Duration(days: 1)),
  weekly('Weekly', Duration(days: 7));

  const BackupSchedule(this.label, this.interval);

  final String label;
  final Duration? interval;
}

extension ThemeModeLabel on ThemeMode {
  String get label => switch (this) {
    ThemeMode.system => 'System',
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
  };
}

const _sortKey = 'pref.sort';
const _newNoteKey = 'pref.newNoteStyle';
const _glassStyleKey = 'pref.glassStyle';
const _reduceTransparencyKey = 'pref.reduceTransparency';
const _adaptiveGlassKey = 'device.adaptiveGlassFrosted';
const _sortOrderKey = 'pref.sortOrder';
const _checkedSortKey = 'pref.checkedSort';
const defaultNoteFontKey = 'pref.noteFont';
const defaultMathResultsKey = 'pref.mathResults';
const _backupScheduleKey = 'backup.schedule';
const _appLockKey = 'pref.appLock';
const _appLockDelayKey = 'pref.appLockDelay';
const _themeModeKey = 'pref.themeMode';
const _accentKey = 'pref.accent';

enum AppLanguage {
  system,
  indonesian,
  malay,
  german,
  english,
  spanish,
  filipino,
  french,
  italian,
  brazilianPortuguese,
  finnish,
  vietnamese,
  turkish,
  russian,
  ukrainian,
  arabic,
}

const _languageKey = 'pref.language';

typedef DisplayPreferences = ({
  ThemeMode mode,
  AppLanguage language,
  AccentColor accent,
  GlassStylePref glass,
  bool reduceTransparency,
  bool? adaptiveGlassFrosted,
});

const DisplayPreferences defaultDisplayPreferences = (
  mode: ThemeMode.system,
  language: AppLanguage.english,
  accent: AccentPreset.yellow,
  glass: GlassStylePref.glass,
  reduceTransparency: false,
  adaptiveGlassFrosted: null,
);

const _displayKeys = [
  _languageKey,
  _themeModeKey,
  _accentKey,
  _glassStyleKey,
  _reduceTransparencyKey,
  _adaptiveGlassKey,
];

DisplayPreferences _displayPreferences(Map<String, Object?> values) => (
  language: _enumFrom(AppLanguage.values, values[_languageKey] as String?, AppLanguage.english),
  mode: _enumFrom(ThemeMode.values, values[_themeModeKey] as String?, ThemeMode.system),
  accent: _accentFrom(values[_accentKey]),
  glass: _glassStyleFrom(values[_glassStyleKey] as String?),
  reduceTransparency: values[_reduceTransparencyKey] == true,
  adaptiveGlassFrosted: values[_adaptiveGlassKey] as bool?,
);

extension Preferences on NotesStore {
  Future<({DisplayPreferences display, bool? appLock})> startupPreferences({
    required bool readAppLock,
  }) async {
    final values = await readMetaEntries(
      readAppLock ? [..._displayKeys, _appLockKey] : _displayKeys,
    );
    return (
      display: _displayPreferences(values),
      appLock: readAppLock ? AppLockCredential(values[_appLockKey]).enabled : null,
    );
  }

  Stream<DisplayPreferences> watchDisplayPreferences() =>
      watchMetaEntries(_displayKeys).map(_displayPreferences).distinct();

  Stream<NoteSort> watchSort() => watchMeta<String>(_sortKey).map(_sortFrom);

  Future<NoteSort> sort() async => _sortFrom(await readMeta<String>(_sortKey));

  Future<void> setSort(NoteSort sort) => writeMeta(_sortKey, sort.name);

  Stream<SortDirection> watchSortOrder() =>
      watchMeta<String>(_sortOrderKey)
          .map((name) => _enumFrom(SortDirection.values, name, SortDirection.natural));

  Future<void> setSortOrder(SortDirection order) => writeMeta(_sortOrderKey, order.name);

  Stream<bool> watchAutoSave() =>
      watchMeta<bool>('pref.autoSave').map((value) => value ?? true).distinct();
  Future<void> setAutoSave(bool value) => writeMeta('pref.autoSave', value);

  Stream<bool> watchAutoCorrection() =>
      watchMeta<bool>('pref.autoCorrection').map((value) => value ?? true).distinct();
  Future<void> setAutoCorrection(bool value) => writeMeta('pref.autoCorrection', value);

  Stream<NoteFont> watchDefaultNoteFont() =>
      watchMeta<String>(defaultNoteFontKey)
          .map((value) => _enumFrom(NoteFont.values, value, NoteFont.inter));
  Future<void> setDefaultNoteFont(NoteFont font) => writeMeta(defaultNoteFontKey, font.name);

  Stream<MathResults> watchDefaultMathResults() =>
      watchMeta<String>(defaultMathResultsKey)
          .map((value) => _enumFrom(MathResults.values, value, MathResults.suggest));

  Future<void> setDefaultMathResults(MathResults value) =>
      writeMeta(defaultMathResultsKey, value.name);

  Stream<BackupSchedule> watchBackupSchedule() =>
      watchMeta<String>(_backupScheduleKey)
          .map((value) => _enumFrom(BackupSchedule.values, value, BackupSchedule.off));

  Future<void> setBackupSchedule(BackupSchedule value) => writeMeta(_backupScheduleKey, value.name);

  Stream<CheckedSort> watchCheckedSort() =>
      watchMeta<String>(_checkedSortKey)
          .map((name) => _enumFrom(CheckedSort.values, name, CheckedSort.manual));

  Future<void> setCheckedSort(CheckedSort value) => writeMeta(_checkedSortKey, value.name);

  Stream<ThemeMode> watchThemeMode() =>
      watchMeta<String>(_themeModeKey)
          .map((name) => _enumFrom(ThemeMode.values, name, ThemeMode.system));

  Future<void> setThemeMode(ThemeMode mode) => writeMeta(_themeModeKey, mode.name);

  Stream<AccentColor> watchAccent() => watchMeta<Object>(_accentKey).map(_accentFrom);

  Future<void> setAccent(AccentPreset accent) => writeMeta(_accentKey, accent.name);

  Future<void> setCustomAccent(int rgb) => writeMeta(_accentKey, rgb & 0xffffff);

  Stream<int> watchFontStep() =>
      watchMeta<int>('pref.fontStep')
          .map((value) => (value ?? defaultFontStep).clamp(0, noteFontScales.length - 1));
  Future<void> setFontStep(int value) =>
      writeMeta('pref.fontStep', value.clamp(0, noteFontScales.length - 1));

  Stream<AppLanguage> watchLanguage() =>
      watchMeta<String>(_languageKey)
          .map((value) => _enumFrom(AppLanguage.values, value, AppLanguage.english));

  Future<void> setLanguage(AppLanguage language) => writeMeta(_languageKey, language.name);

  Future<AppLockCredential> appLockCredential() async =>
      AppLockCredential(await readMeta<Object>(_appLockKey));

  Stream<AppLockCredential> watchAppLockCredential() =>
      watchMeta<Object>(_appLockKey).map(AppLockCredential.new);

  Future<bool> replaceAppLock(AppLockCredential previous, AppLockCredential next) =>
      replaceMetaIfCurrent(_appLockKey, previous.stored, next.stored);

  Future<bool> appLock() async => (await appLockCredential()).enabled;

  Stream<bool> watchAppLock() =>
      watchAppLockCredential().map((credential) => credential.enabled).distinct();

  Future<void> setAppLock(bool value) => writeMeta(_appLockKey, value);

  Future<AppLockDelay> appLockDelay() async => _enumFrom(
    AppLockDelay.values,
    await readMeta<String>(_appLockDelayKey),
    AppLockDelay.immediately,
  );

  Stream<AppLockDelay> watchAppLockDelay() =>
      watchMeta<String>(_appLockDelayKey)
          .map((name) => _enumFrom(AppLockDelay.values, name, AppLockDelay.immediately));

  Future<void> setAppLockDelay(AppLockDelay value) => writeMeta(_appLockDelayKey, value.name);

  Future<NewNoteStyle> newNoteStyle() async {
    final name = await readMeta<String>(_newNoteKey);
    return NewNoteStyle.values.asNameMap()[name] ?? NewNoteStyle.title;
  }

  Stream<NewNoteStyle> watchNewNoteStyle() =>
      watchMeta<String>(_newNoteKey)
          .map((name) => NewNoteStyle.values.asNameMap()[name] ?? NewNoteStyle.title);

  Future<void> setNewNoteStyle(NewNoteStyle style) => writeMeta(_newNoteKey, style.name);

  Future<GlassStylePref> glassStyle() async =>
      _glassStyleFrom(await readMeta<String>(_glassStyleKey));

  Stream<GlassStylePref> watchGlassStyle() =>
      watchMeta<String>(_glassStyleKey).map(_glassStyleFrom);

  Future<void> setGlassStyle(GlassStylePref style) async {
    await writeMeta(_glassStyleKey, style.name);
    await deleteMeta(_adaptiveGlassKey);
  }

  Future<bool> reduceTransparency() async => await readMeta<bool>(_reduceTransparencyKey) ?? false;

  Stream<bool> watchReduceTransparency() =>
      watchMeta<bool>(_reduceTransparencyKey).map((value) => value ?? false);

  Future<void> setReduceTransparency(bool value) async {
    await writeMeta(_reduceTransparencyKey, value);
    if (!value) await deleteMeta(_adaptiveGlassKey);
  }

  /// The automatic tier is local and independent of Reduce Transparency.
  Future<bool?> adaptiveGlassFrosted() => readMeta<bool>(_adaptiveGlassKey);

  Future<void> setAdaptiveGlassFrosted(bool frosted) => writeMeta(_adaptiveGlassKey, frosted);
}

AccentColor _accentFrom(Object? value) {
  if (value is int && value >= 0 && value <= 0xffffff) return CustomAccent(value);
  return AccentPreset.values.asNameMap()[value] ?? AccentPreset.yellow;
}

GlassStylePref _glassStyleFrom(String? name) =>
    GlassStylePref.values.asNameMap()[name] ?? GlassStylePref.glass;

NoteSort _sortFrom(String? name) => NoteSort.values.asNameMap()[name] ?? NoteSort.dateEdited;

T _enumFrom<T extends Enum>(List<T> values, String? name, T fallback) =>
    values.asNameMap()[name] ?? fallback;

const noteFontScales = [0.8, 0.87, 0.94, 1.0, 1.1, 1.2, 1.35];
const defaultFontStep = 3;

double effectiveNoteScale(NoteTextSize size, int step) =>
    size == NoteTextSize.standard ? noteFontScales[step] : size.scale;
