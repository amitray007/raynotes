import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../data/models.dart';
import '../data/preferences.dart';
import '../data/store.dart' show NotesStore, defaultFolderId;
import '../theme/tokens.dart';
import 'app_localizations.dart';
import 'app_localizations_en.dart';

export 'app_localizations.dart';

final englishStrings = AppLocalizationsEn();

extension LocalizedContext on BuildContext {
  // Also used by standalone editor widgets hosted without RaynotesApp.
  AppLocalizations get l10n => AppLocalizations.of(this) ?? englishStrings;

  DateFormat dateFormat(String skeleton) => DateFormat(skeleton, l10n.dateLocale);

  String decimal(num value, {int? digits}) => l10n.decimal(value, digits: digits);
}

final _decimalFormats = <(String, int?), NumberFormat>{};

extension LocalizedFormats on AppLocalizations {
  // intl ships en_US date data before Flutter loads its locale data.
  String get dateLocale => localeName == 'en' ? 'en_US' : localeName;

  String decimal(num value, {int? digits}) {
    final format = _decimalFormats.putIfAbsent((localeName, digits), () {
      final format = NumberFormat.decimalPattern(localeName);
      if (digits != null) {
        format.minimumFractionDigits = digits;
        format.maximumFractionDigits = digits;
      }
      return format;
    });
    return format.format(value);
  }
}

// Use the existing preference key so the new locale shares the same setting
// and existing language choices remain readable by older builds.
const _languagePreferenceKey = 'pref.language';
const thaiLanguage = 'thai';
final _legacyLanguages = AppLanguage.values.asNameMap();

extension LanguagePreference on NotesStore {
  Future<String?> readLanguageName() => readMeta<String>(_languagePreferenceKey);

  Stream<String> watchLanguageName() => watchMeta<String>(_languagePreferenceKey)
      .map(
        (name) => name == thaiLanguage
            ? thaiLanguage
            : (_legacyLanguages[name]?.name ?? AppLanguage.english.name),
      )
      .distinct();

  Future<void> setLanguageName(String name) => writeMeta(_languagePreferenceKey, name);
}

extension StoredLanguage on String {
  Locale? get appLocale => this == thaiLanguage
      ? const Locale('th')
      : (_legacyLanguages[this] ?? AppLanguage.english).locale;

  String languageName(AppLocalizations l10n) => this == thaiLanguage
      ? l10n.thai
      : (_legacyLanguages[this] ?? AppLanguage.english).endonym(l10n);
}

extension LanguageLocale on AppLanguage {
  Locale? get locale => switch (this) {
    AppLanguage.system => null,
    AppLanguage.indonesian => const Locale('id'),
    AppLanguage.malay => const Locale('ms'),
    AppLanguage.german => const Locale('de'),
    AppLanguage.english => const Locale('en'),
    AppLanguage.spanish => const Locale('es'),
    AppLanguage.filipino => const Locale('fil'),
    AppLanguage.french => const Locale('fr'),
    AppLanguage.italian => const Locale('it'),
    AppLanguage.brazilianPortuguese => const Locale('pt'),
    AppLanguage.finnish => const Locale('fi'),
    AppLanguage.vietnamese => const Locale('vi'),
    AppLanguage.turkish => const Locale('tr'),
    AppLanguage.russian => const Locale('ru'),
    AppLanguage.ukrainian => const Locale('uk'),
    AppLanguage.arabic => const Locale('ar'),
  };

  String endonym(AppLocalizations l10n) => switch (this) {
    AppLanguage.system => l10n.systemLanguage,
    AppLanguage.indonesian => l10n.indonesian,
    AppLanguage.malay => l10n.malay,
    AppLanguage.german => l10n.german,
    AppLanguage.english => l10n.english,
    AppLanguage.spanish => l10n.spanish,
    AppLanguage.filipino => l10n.filipino,
    AppLanguage.french => l10n.french,
    AppLanguage.italian => l10n.italian,
    AppLanguage.brazilianPortuguese => l10n.brazilianPortuguese,
    AppLanguage.finnish => l10n.finnish,
    AppLanguage.vietnamese => l10n.vietnamese,
    AppLanguage.turkish => l10n.turkish,
    AppLanguage.russian => l10n.russian,
    AppLanguage.ukrainian => l10n.ukrainian,
    AppLanguage.arabic => l10n.arabic,
  };
}

extension LocalizedNoteSort on NoteSort {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    NoteSort.dateEdited => l10n.dateEdited,
    NoteSort.dateCreated => l10n.dateCreated,
    NoteSort.title => l10n.title,
  };
}

extension LocalizedNewNoteStyle on NewNoteStyle {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    NewNoteStyle.title => l10n.title,
    NewNoteStyle.heading => l10n.heading,
    NewNoteStyle.subheading => l10n.subheading,
    NewNoteStyle.body => l10n.body,
  };
}

extension LocalizedCheckedSort on CheckedSort {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    CheckedSort.manual => l10n.manually,
    CheckedSort.automatic => l10n.automatically,
  };
}

extension LocalizedGlassStylePref on GlassStylePref {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    GlassStylePref.glass => l10n.glass,
    GlassStylePref.classic => l10n.classic,
  };
}

extension LocalizedBackupSchedule on BackupSchedule {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    BackupSchedule.off => l10n.off,
    BackupSchedule.daily => l10n.daily,
    BackupSchedule.weekly => l10n.weekly,
  };
}

extension LocalizedAppLockDelay on AppLockDelay {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    AppLockDelay.immediately => l10n.immediately,
    AppLockDelay.oneMinute => l10n.appLockDelayMinutes(1),
    AppLockDelay.fiveMinutes => l10n.appLockDelayMinutes(5),
  };
}

extension LocalizedMathResults on MathResults {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    MathResults.insert => l10n.insertResults,
    MathResults.suggest => l10n.suggestResult,
    MathResults.off => l10n.off,
  };
}

extension LocalizedAttachmentView on AttachmentView {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    AttachmentView.small => l10n.small,
    AttachmentView.large => l10n.large,
  };
}

extension LocalizedNoteTextSize on NoteTextSize {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    NoteTextSize.small => l10n.small,
    NoteTextSize.standard => l10n.defaultLabel,
    NoteTextSize.large => l10n.large,
  };
}

extension LocalizedNoteFont on NoteFont {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    NoteFont.inter => 'Inter',
    NoteFont.serif => l10n.serif,
    NoteFont.monospace => l10n.monospace,
  };
}

extension LocalizedPageBackground on PageBackground {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    PageBackground.none => l10n.none,
    PageBackground.cream => l10n.cream,
    PageBackground.rose => l10n.rose,
    PageBackground.sage => l10n.sage,
    PageBackground.blue => l10n.blue,
  };
}

extension LocalizedFolderColor on FolderColor {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    FolderColor.yellow => l10n.yellow,
    FolderColor.orange => l10n.orange,
    FolderColor.red => l10n.red,
    FolderColor.pink => l10n.pink,
    FolderColor.purple => l10n.purple,
    FolderColor.indigo => l10n.indigo,
    FolderColor.blue => l10n.blue,
    FolderColor.cyan => l10n.cyan,
  };
}

extension LocalizedAccentPreset on AccentPreset {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    AccentPreset.yellow => l10n.yellow,
    AccentPreset.orange => l10n.orange,
    AccentPreset.red => l10n.red,
    AccentPreset.pink => l10n.pink,
    AccentPreset.purple => l10n.purple,
    AccentPreset.indigo => l10n.indigo,
    AccentPreset.blue => l10n.blue,
    AccentPreset.green => l10n.green,
    AccentPreset.cyan => l10n.cyan,
    AccentPreset.teal => l10n.teal,
  };
}

extension LocalizedSortDirection on SortDirection {
  String localizedLabel(AppLocalizations l10n, NoteSort sort) => switch ((sort, this)) {
    (NoteSort.title, SortDirection.natural) => l10n.aToZ,
    (NoteSort.title, SortDirection.reversed) => l10n.zToA,
    (_, SortDirection.natural) => l10n.newestFirst,
    (_, SortDirection.reversed) => l10n.oldestFirst,
  };
}

extension LocalizedFolder on Folder {
  String localizedName(AppLocalizations l10n) => id == defaultFolderId ? l10n.notes : name;
}

String formatBytes(int bytes, [AppLocalizations? strings]) {
  final l10n = strings ?? englishStrings;
  if (bytes < 1024) return l10n.byteCount(l10n.decimal(bytes));
  if (bytes < 1024 * 1024) return l10n.kilobyteCount(l10n.decimal(bytes / 1024, digits: 1));
  return l10n.megabyteCount(l10n.decimal(bytes / (1024 * 1024), digits: 1));
}
