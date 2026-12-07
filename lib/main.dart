import 'dart:async';

import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app.dart';
import 'bench/benchmark.dart';
import 'data/database.dart';
import 'data/demo_seed.dart';
import 'data/note_lock.dart';
import 'data/preferences.dart';
import 'data/store.dart';
import 'platform/attachment_open.dart';
import 'sync/sync_engine.dart';

Future<void> main() async {
  if (benchEnabled) {
    await runBench(initialize: _initialize, launch: _launch);
    return;
  }
  await _initialize();
  final store = await NotesStore.open(await openNotesDatabase());
  await _launch(store);
}

Future<void> _initialize() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    // Keep decoded, off-screen photos from filling the default 100 MiB cache.
    PaintingBinding.instance.imageCache.maximumSizeBytes = 32 * 1024 * 1024;
  }
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
}

Future<void> _launch(NotesStore store) async {
  final initialFrosted = await store.adaptiveGlassFrosted();
  final sync = SyncEngine(store);
  // Uses the platform's own AES and PBKDF2 where it has them.
  FlutterCryptography.enable();
  runApp(
    RaynotesApp(
      store: store,
      sync: sync,
      locker: NoteLocker(
        onLock: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? () => unawaited(attachmentOpens.closeAll())
            : null,
      ),
      initialFrosted: initialFrosted,
      androidEntries: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
    ),
  );
  unawaited(
    afterFirstFrame(() async {
      unawaited(LiquidGlassWidgets.initialize(warmUpDrawWhenIdle: true));
      if (!benchEnabled && demoMode) await seedDemoNotes(store);
      await sync.start();
    }),
  );
}

/// Queues work after the first framework frame, even if the page remains idle.
@visibleForTesting
Future<void> afterFirstFrame(Future<void> Function() start) async {
  await WidgetsBinding.instance.endOfFrame;
  await Future<void>(start);
}
