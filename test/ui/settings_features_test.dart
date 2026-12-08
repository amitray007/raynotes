import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/app.dart';
import 'package:raynotes/data/app_passcode.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/settings/lock_pages.dart';
import 'package:raynotes/ui/settings/math_page.dart';
import 'package:raynotes/ui/settings/passcode_entry.dart';
import 'package:raynotes/ui/settings_screen.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

void main() {
  late NotesStore store;
  late NoteLocker locker;
  setUp(() async {
    final db = await newDatabaseFactoryMemory().openDatabase('settings');
    addTearDown(db.close);
    store = await NotesStore.open(db);
    locker = NoteLocker();
    addTearDown(locker.dispose);
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      AppScope(
        store: store,
        sync: SyncEngine(store),
        locker: locker,
        child: MaterialApp(
          theme: notesTheme(Brightness.light),
          builder: (_, child) =>
              lg.GlassAccessibilityScope(reduceTransparency: true, child: child!),
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Language saves the system or English choice and reopens it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(480, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, const SettingsScreen());
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    Finder checked(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.selected == true),
    );
    expect(checked('English'), findsOneWidget);
    await tester.tap(find.text('System Language'));
    await tester.pumpAndSettle();
    expect(checked('System Language'), findsOneWidget);
    expect(
      (await tester.runAsync(() => store.startupPreferences(readAppLock: true)))!.display.language,
      AppLanguage.system,
    );
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    expect(checked('System Language'), findsOneWidget);
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => store.watchLanguage().first), AppLanguage.english);
  });

  testWidgets('Math Results links to examples and still sets the new-note default', (tester) async {
    await open(tester, const MathResultsPage());
    await tester.tap(find.text('Insert Results'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(() => store.createNote()))!.mathResults, MathResults.insert);
    await tester.tap(find.text('Math Examples'));
    await tester.pumpAndSettle();
    expect(find.text('How it works'), findsOneWidget);
    expect(find.text('2 + 2 * 2 = 6'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Math Results'), findsOneWidget);
  });

  testWidgets('set, confirm, change and remove a passcode', (tester) async {
    await open(tester, AppLockSettings(checkDevice: () async => false));
    Future<void> press(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    Future<String?> submit(String pin) async {
      final entry = tester.widget<PasscodeEntry>(find.byType(PasscodeEntry));
      final result = await tester.runAsync(() => entry.onSubmit(pin));
      await tester.pumpAndSettle();
      return result;
    }

    await press('Create Passcode');
    await tester.enterText(find.byType(CupertinoTextField), '012345');
    await press('Continue');
    expect(find.text('Confirm your passcode'), findsOneWidget);
    await tester.enterText(find.byType(CupertinoTextField), '999999');
    await press('Continue');
    expect(find.text('Passcodes don’t match.'), findsOneWidget);
    await submit('012345');
    expect((await tester.runAsync(store.appLockCredential))!.passcodeHash, isNotNull);
    await press('Change Passcode');
    expect(await submit('000000'), 'Incorrect passcode.');
    await submit('012345');
    await submit('001122');
    await submit('001122');
    await press('Turn Off App Lock');
    expect(await submit('012345'), 'Incorrect passcode.');
    expect(await tester.runAsync(store.appLock), isTrue);
    await submit('001122');
    expect(await tester.runAsync(store.appLock), isFalse);
    expect(find.text('Create Passcode'), findsOneWidget);
  });

  testWidgets('a device with a screen lock uses its credential', (tester) async {
    bool approve = false;
    await open(
      tester,
      AppLockSettings(checkDevice: () async => true, authenticate: (_) async => approve),
    );
    expect(find.text('Create Passcode'), findsNothing);
    Future<void> toggle(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await toggle('Set Up App Lock');
    expect(await tester.runAsync(store.appLock), isFalse);
    approve = true;
    await toggle('Set Up App Lock');
    expect((await tester.runAsync(store.appLockCredential))!.stored, true);
    await toggle('Turn Off App Lock');
    expect(await tester.runAsync(store.appLock), isFalse);
  });

  testWidgets('passcode covers notes on startup and after returning', (tester) async {
    final hash = (await tester.runAsync(() => AppPasscode.hash('012345')))!;
    await tester.runAsync(
      () async => store.replaceAppLock(await store.appLockCredential(), AppLockCredential(hash)),
    );
    final sync = SyncEngine(store);
    addTearDown(sync.dispose);
    await tester.pumpWidget(
      RaynotesApp(store: store, sync: sync, locker: locker, initialAppLock: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('All Notes'), findsNothing);
    Future<String?> unlock(String pin) async {
      final entry = tester.widget<PasscodeEntry>(find.byType(PasscodeEntry));
      final result = await tester.runAsync(() => entry.onSubmit(pin));
      await tester.pumpAndSettle();
      return result;
    }

    expect(await unlock('000000'), 'Incorrect passcode.');
    expect(find.text('All Notes'), findsNothing);
    await unlock('012345');
    expect(find.text('All Notes'), findsOneWidget);
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Math Results'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Math Results'), findsNothing);
    expect(find.text('Enter your passcode'), findsOneWidget);
  });
}
