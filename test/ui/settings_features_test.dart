import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/app.dart';
import 'package:raynotes/data/app_passcode.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/settings/appearance.dart';
import 'package:raynotes/ui/settings/backup_page.dart';
import 'package:raynotes/ui/settings/lock_pages.dart';
import 'package:raynotes/ui/settings/math_page.dart';
import 'package:raynotes/ui/settings/passcode_entry.dart';
import 'package:raynotes/ui/settings_screen.dart';
import 'package:raynotes/ui/user_guide_screen.dart';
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

  testWidgets('appearance uses a grey section label and a green Auto switch', (tester) async {
    await open(tester, const AppearancePage());
    final title = tester.widget<Text>(find.text('Theme'));
    expect(title.style?.fontSize, 13);
    expect(title.style?.color, NotesColors.light.secondaryLabel);
    final toggle = tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch));
    expect(toggle.value, isTrue);
    expect(toggle.activeTrackColor, CupertinoColors.systemGreen);
  });

  testWidgets('Auto Save explains the setting in one line', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, const SettingsScreen());
    await tester.tap(find.text('Auto Save'));
    await tester.pumpAndSettle();
    final footer = find.text('Save notes as you type.');
    expect(tester.getSize(footer).height, lessThan(22));
  });

  testWidgets('Local Backup warns about uninstalling only for the app folder', (tester) async {
    const warning = 'Uninstalling Raynotes deletes these backups.';
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('raynotes/backup-folder');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async =>
          call.method == 'pick' ? {'name': 'Documents', 'uri': 'tree'} : <String, String>{},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pumpAndSettle();
      }
    }

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, const BackupPage());
    await tester.tap(find.text('Local Backup'));
    await settle();
    expect(find.text(warning), findsOneWidget);
    await tester.tap(find.text('Backup Folder'));
    await settle();
    await tester.tap(find.text('Choose Folder…'));
    await settle();
    expect(find.text('Documents'), findsOneWidget);
    expect(find.text(warning), findsNothing);
  });

  testWidgets('User Guide body uses the primary text colour', (tester) async {
    await open(tester, const UserGuideScreen());
    final body = find.textContaining('Folders keep related notes');
    expect(tester.widget<Text>(body).style?.color, NotesColors.light.label);
  });

  testWidgets('Math Results links to examples and still sets the new-note default', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, const MathResultsPage());
    await tester.tap(find.text('Insert Results'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(() => store.createNote()))!.mathResults, MathResults.insert);
    await tester.tap(find.text('Math Examples'));
    await tester.pumpAndSettle();
    expect(find.text('How it works'), findsOneWidget);
    expect(find.text('2 + 2 * 2 = 6'), findsOneWidget);
    expect(find.text('Percentages'), findsOneWidget);
    final sums = find.byWidgetPredicate(
      (w) => w is Text && (w.textSpan?.toPlainText().contains(' = ') ?? false),
    );
    expect(sums, findsNWidgets(14));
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

  testWidgets('Note Lock names each obscured edit field before and after typing', (tester) async {
    await open(tester, const NoteLockSettings());
    await tester.tap(find.text('Create Password'));
    await tester.pumpAndSettle();

    void checkFields() {
      for (final label in ['Password', 'Verify']) {
        final node = tester.getSemantics(find.bySemanticsLabel(label));
        expect(node.label, label);
        expect(node.flagsCollection.isTextField, isTrue);
        expect(node.flagsCollection.isObscured, isTrue);
        expect(node.value, isNot(contains('secret')));
      }
    }

    checkFields();
    final fields = find.byType(CupertinoTextField);
    expect(fields, findsNWidgets(2));
    for (var index = 0; index < 2; index++) {
      await tester.enterText(fields.at(index), 'secret');
      await tester.pumpAndSettle();
    }
    checkFields();
  });

  testWidgets('a transferred device-only draft can be discarded without a password', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await tester.runAsync(() async {
      final note = await store.createNote(document: noteDocumentFromLines(['Old phone']));
      await locker.quarantineDraft(store, note, noteDocumentFromLines(['Draft']), null);
    });
    FlutterSecureStorage.setMockInitialValues({});
    await open(tester, const NoteLockSettings());
    await tester.tap(find.text('Recover Locked Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Old phone'));
    await tester.pumpAndSettle();
    expect(find.text('This draft can only open on the device where you wrote it.'), findsOneWidget);
    expect(find.text('Recover Draft'), findsNothing);
    await tester.tap(find.text('Discard Draft'));
    await tester.pumpAndSettle();
    expect(find.text('Discard Draft?'), findsOneWidget);
    await tester.tap(find.text('Discard Draft'));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(store.lockRecoveries), isEmpty);
  });

  testWidgets('temporary draft key error offers Try Again and never Discard', (tester) async {
    final storage = _IntermittentDraftStorage();
    await tester.runAsync(() async {
      // Sembast's cooperative timers never fire under the fake test clock.
      final db = await newDatabaseFactoryMemory().openDatabase('draft-settings');
      addTearDown(db.close);
      store = await NotesStore.open(db, draftStorage: storage);

      final note = await store.createNote(document: noteDocumentFromLines(['Draft title']));
      await locker.quarantineDraft(store, note, noteDocumentFromLines(['Draft body']), null);
    });
    storage.unavailable = true;
    await open(tester, const NoteLockSettings());
    // Storage and store reads finish on real async time; a spinner would keep
    // pumpAndSettle from ever returning while they wait.
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(finder, findsOneWidget);
    }

    await tester.tap(find.text('Recover Locked Notes'));
    await waitFor(find.text('Draft title'));
    await tester.tap(find.text('Draft title'));
    await waitFor(find.text('The draft key is temporarily unavailable.'));
    expect(find.text('Discard Draft'), findsNothing);

    storage.unavailable = false;
    await tester.tap(find.text('Try Again'));
    await waitFor(find.text('Recover Draft'));
    expect(find.text('Discard Draft'), findsNothing);
    expect(await tester.runAsync(store.lockRecoveries), hasLength(1));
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
    // A Sembast snapshot can be waiting on its cooperative read timer.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('passcode covers notes on startup and after returning with the same v1 verifier', (
    tester,
  ) async {
    const android = MethodChannel('raynotes/android');
    final protected = <bool>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(android, (call) async {
      if (call.method == 'protectRecents') protected.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(android, null));
    const hash = 'v1:AAECAwQFBgcICQoLDA0ODw==:UTlLVv5gSoMgRDHVh6jC2Zxc1zX/hZV7edf76/tYV0M=';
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
    expect((await tester.runAsync(store.appLockCredential))!.passcodeHash, hash);
    expect(find.text('All Notes'), findsNothing);
    await unlock('012345');
    expect(find.text('All Notes'), findsOneWidget);
    expect((await tester.runAsync(store.appLockCredential))!.passcodeHash, hash);
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Math Results'), findsOneWidget);
    // Overview can leave the Activity visible and only send inactive -> resumed.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('Math Results'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Enter your passcode'), findsOneWidget);
    await unlock('012345');
    expect(find.text('Math Results'), findsOneWidget);

    await tester.runAsync(() => store.setAppLockDelay(AppLockDelay.oneMinute));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('Math Results'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Math Results'), findsOneWidget);

    await tester.runAsync(() => store.setAppLockDelay(AppLockDelay.immediately));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Math Results'), findsNothing);
    expect(find.text('Enter your passcode'), findsOneWidget);
    expect(protected, [true]);
    await tester.runAsync(() => store.setAppLock(false));
    await tester.pumpAndSettle();
    expect(protected, [true, false]);
    expect(find.text('Math Results'), findsOneWidget);
  });
}

class _IntermittentDraftStorage extends FlutterSecureStorage {
  bool unavailable = false;
  String? value;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (unavailable) throw PlatformException(code: 'keystore-unavailable');
    return value;
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    this.value = value;
  }
}
