import 'dart:async';

import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app.dart';
import 'bench/benchmark.dart';
import 'bench/frame_log.dart';
import 'data/blobs/binary_resolver.dart';
import 'data/blobs/blob_gc.dart';
import 'data/blobs/blob_migration.dart';
import 'data/blobs/blob_store.dart';
import 'data/database.dart';
import 'data/demo_seed.dart';
import 'data/local_backups.dart' deferred as backups;
import 'data/note_lock.dart';
import 'data/preferences.dart';
import 'data/storage_health.dart';
import 'data/store.dart';
import 'platform/attachment_open.dart';
import 'platform/attachment_web_stub.dart'
    if (dart.library.js_interop) 'platform/attachment_web.dart';
import 'l10n/strings.dart';
import 'sync/sync_engine.dart';
import 'ui/onboarding/welcome.dart' deferred as onboarding;
import 'ui/storage_notices.dart';

/// Set once sync starts; blobs missing on this device are fetched through it.
SyncEngine? _sync;

Future<void> main() async {
  final blobs = Completer<BlobStore?>();
  final binaries = BinaryResolver(
    store: blobs.future,
    fetchBlob: (id) async => await _sync?.fetchBlob(id),
    availableBlobs: () => _sync?.availableBlobs,
  );
  if (benchEnabled) {
    await runBench(
      initialize: _initialize,
      launch: (store) => _launch(store, blobs),
      binaries: binaries,
    );
    return;
  }
  await _initialize();
  if (frameLogEnabled) startFrameLog();
  final health = StorageHealth();
  final store = await NotesStore.open(await openNotesDatabase(health), binaries: binaries);
  await _launch(store, blobs, health: health);
}

Future<void> _initialize() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    // Keep decoded, off-screen photos from filling the default 100 MiB cache.
    PaintingBinding.instance.imageCache.maximumSizeBytes = 32 * 1024 * 1024;
  }
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
}

Future<void> _launch(NotesStore store, Completer<BlobStore?> blobs, {StorageHealth? health}) async {
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final (initial, language) = await (
    store.startupPreferences(readAppLock: true),
    store.readLanguageName(),
  ).wait;
  FolderOverview? overview;
  if (android && initial.appLock == false) {
    try {
      overview = await store.readFolderOverview();
    } catch (error) {
      debugPrint('Couldn’t load initial Folders: ${error.runtimeType}');
    }
  }
  if (benchEnabled) markStartup('preferences_ready');
  // Uses the platform's own AES and PBKDF2 where it has them.
  FlutterCryptography.enable();
  final sync = SyncEngine(store, blobs: blobs.future);
  _sync = sync;
  // Rows that the damage took are still on the server.
  if (health != null && health.damaged) await sync.pullEverything();
  runApp(
    RaynotesApp(
      store: store,
      binaries: store.binaries,
      sync: sync,
      locker: NoteLocker(
        onLock: kIsWeb
            ? closeWebAttachments
            : android
            ? () => unawaited(attachmentOpens.closeAll())
            : null,
      ),
      initialDisplay: initial.display,
      initialFolderOverview: overview,
      initialLanguageName: language,
      initialAppLock: initial.appLock,
      androidEntries: android,
    ),
  );
  if (benchEnabled) markStartup('run_app');
  unawaited(afterFirstFrame(() async => blobs.complete(await _openBlobs())));
  unawaited(
    afterFirstFrame(() async {
      if (benchEnabled) markStartup('post_framework_frame');
      await _waitForFirstPaint();
      // Android loads glass shaders when used. The sample draw can stall its raster thread.
      if (android && !kReleaseMode) GlassPerformanceMonitor.start();
      await Future.wait([
        if (!android)
          _whenIdle('warm shaders', () => LiquidGlassWidgets.initialize(warmUpDrawWhenIdle: true)),
        if (android) _whenIdle('clean attachment cache', attachmentOpens.clearStale),
        if (!benchEnabled && !demoMode) _whenIdle('open Welcome', () => _showWelcome(store, sync)),
        if (health != null)
          _whenIdle(
            'watch the notes file',
            () async => StorageNotices(health, () => raynotesNavigator),
          ),
        if (!benchEnabled && !demoMode && android)
          _whenIdle('start local backups', () => _startLocalBackups(store)),
        if (!benchEnabled && blobWritesEnabled)
          _whenIdle('migrate note media', () async {
            final localBlobs = await blobs.future;
            if (localBlobs == null) return;
            final migration = BlobMigration(store, localBlobs);
            while (!await migration.run()) {
              await Future<void>.delayed(const Duration(seconds: 5));
            }
            await BlobGc(store, localBlobs).run();
          }),
        _whenIdle('start sync', () async {
          if (!benchEnabled && demoMode) await seedDemoNotes(store);
          await sync.start();
        }),
      ]);
    }),
  );
}

Future<BlobStore?> _openBlobs() async {
  try {
    return await openBlobStore();
  } catch (error) {
    debugPrint('Couldn’t open blob store: ${error.runtimeType}');
    return null;
  }
}

Future<void> _waitForFirstPaint() async {
  final binding = WidgetsBinding.instance;
  // CanvasKit can buffer timing feedback until another frame arrives.
  // Wait for localization to allow painting before requesting an extra frame.
  final retry = kIsWeb && !benchEnabled && !binding.firstFrameRasterized
      ? Timer.periodic(const Duration(milliseconds: 150), (_) {
          if (binding.sendFramesToEngine && !binding.firstFrameRasterized) {
            binding.scheduleFrame();
          }
        })
      : null;
  try {
    await binding.waitUntilFirstFrameRasterized;
  } finally {
    retry?.cancel();
  }
}

Future<void> _whenIdle(String operation, Future<void> Function() start) =>
    SchedulerBinding.instance.scheduleTask(() async {
      try {
        await start();
      } catch (error) {
        debugPrint('Couldn’t $operation: ${error.runtimeType}');
      }
    }, Priority.idle);

Future<void> _showWelcome(NotesStore store, SyncEngine sync) async {
  if (!await store.welcomeNeeded()) return;
  await onboarding.loadLibrary();
  final navigator = raynotesNavigator;
  if (navigator == null) return;
  await onboarding.showWelcome(navigator, store, onSeeded: sync.noteLocalChange);
}

Future<void> _startLocalBackups(NotesStore store) async {
  await backups.loadLibrary();
  backups.localBackups(store).startAutomatic();
}

/// Queues work after the first framework frame, even if the page remains idle.
@visibleForTesting
Future<void> afterFirstFrame(Future<void> Function() start) async {
  await WidgetsBinding.instance.endOfFrame;
  await Future<void>(start);
}
