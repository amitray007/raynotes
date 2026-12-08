import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/l10n/app_localizations_ru.dart';
import 'package:raynotes/l10n/strings.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/ui/folders_screen.dart';
import 'package:raynotes/ui/widgets/glass.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

Future<(NotesStore, Future<void> Function())> _launch(
  WidgetTester tester,
  AppLanguage language, {
  VoidCallback? afterInitialPump,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final (db, store) = (await tester.runAsync(() async {
    final db = await newDatabaseFactoryMemory().openDatabase('locale.db');
    final store = await NotesStore.open(db);
    await store.setReduceTransparency(true);
    await store.setLanguage(language);
    await store.createNote(document: noteDocumentFromLines(['Packing', 'Bring a notebook.']));
    return (db, store);
  }))!;
  final sync = SyncEngine(store);
  final locker = NoteLocker(iterations: 1);
  addTearDown(() async {
    sync.dispose();
    locker.dispose();
    await db.close();
  });
  Future<void> launch() async {
    final (initial, language) = (await tester.runAsync(
      () => (store.startupPreferences(readAppLock: false), store.readLanguageName()).wait,
    ))!;
    await tester.pumpWidget(
      RaynotesApp(
        store: store,
        sync: sync,
        locker: locker,
        initialDisplay: initial.display,
        initialLanguageName: language,
      ),
    );
    afterInitialPump?.call();
    await tester.pumpAndSettle();
  }

  await launch();
  return (store, launch);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('German system language appears without an English startup frame', (tester) async {
    tester.binding.platformDispatcher.localesTestValue = const [Locale('de', 'DE')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);

    await _launch(
      tester,
      AppLanguage.system,
      afterInitialPump: () => expect(find.text('Folders'), findsNothing),
    );
    expect(find.text('Ordner'), findsWidgets);
  });

  testWidgets('language choice applies on the open page and survives a fresh app', (tester) async {
    tester.binding.platformDispatcher.localesTestValue = const [Locale('fi', 'FI')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    final (store, launch) = await _launch(tester, AppLanguage.english);
    await _tap(tester, find.text('Settings'));
    await _tap(tester, find.text('Language'));
    await _tap(tester, find.text('Deutsch'));
    expect(find.text('Sprache'), findsOneWidget);
    expect(find.text('Deutsch'), findsWidgets);
    expect(await tester.runAsync(() => store.watchLanguage().first), AppLanguage.german);

    await tester.pumpWidget(const SizedBox.shrink());
    await launch();
    expect(find.text('Ordner'), findsWidgets);

    await _tap(tester, find.text('Einstellungen'));
    await _tap(tester, find.text('Sprache'));
    final systemLabel = tester.element(find.text('Sprache')).l10n.systemLanguage;
    await _tap(tester, find.text(systemLabel));
    expect(find.text('Kieli'), findsOneWidget);
    expect(await tester.runAsync(() => store.watchLanguage().first), AppLanguage.system);
  });

  testWidgets('Thai applies immediately and survives a fresh app', (tester) async {
    final (store, launch) = await _launch(tester, AppLanguage.english);
    await _tap(tester, find.text('Settings'));
    await _tap(tester, find.text('Language'));
    final thai = find.text('ไทย');
    await tester.scrollUntilVisible(thai, 350);
    await _tap(tester, thai);
    expect(find.text('ภาษา'), findsOneWidget);
    expect(await tester.runAsync(store.readLanguageName), thaiLanguage);

    await tester.pumpWidget(const SizedBox.shrink());
    await launch();
    expect(find.text('โฟลเดอร์'), findsWidgets);
    expect(tester.element(find.byType(FoldersScreen)).l10n.noteCount(2), '2 โน้ต');
  });

  test('Russian note counts distinguish one, few and many', () {
    final strings = AppLocalizationsRu();
    expect(strings.noteCount(1), '1 заметка');
    expect(strings.noteCount(2), '2 заметки');
    expect(strings.noteCount(5), '5 заметок');
  });

  for (final language in [AppLanguage.german, AppLanguage.french, AppLanguage.arabic]) {
    testWidgets('${language.name} list, editor menu and Settings fit at 390 px', (tester) async {
      await _launch(tester, language);
      final strings = tester.element(find.byType(FoldersScreen)).l10n;
      expect(strings.localeName, language.locale!.languageCode);
      final direction = language == AppLanguage.arabic ? TextDirection.rtl : TextDirection.ltr;
      expect(Directionality.of(tester.element(find.text(strings.folders).first)), direction);
      await _tap(tester, find.text(strings.allNotes));
      expect(find.text(strings.noteCount(1)), findsWidgets);
      await _tap(tester, find.text('Packing'));
      await _tap(
        tester,
        find.byWidgetPredicate((widget) => widget is BarIcon && widget.label == strings.more),
      );
      expect(find.text(strings.findInNote), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final back = find.byWidgetPredicate(
        (widget) => widget is GlassIconButton && widget.label == strings.back,
      );
      expect(
        tester.widget<GlassIconButton>(back).icon,
        direction == TextDirection.rtl ? CupertinoIcons.chevron_right : CupertinoIcons.chevron_back,
      );
      await _tap(tester, back);
      await _tap(tester, back);
      await _tap(tester, find.text(strings.settings));
      expect(find.text(strings.language), findsOneWidget);
      expect(
        find.byIcon(
          direction == TextDirection.rtl
              ? CupertinoIcons.chevron_left
              : CupertinoIcons.chevron_forward,
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
