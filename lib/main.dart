import 'dart:async';

import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app.dart';
import 'bench/benchmark.dart';
import 'data/database.dart';
import 'data/demo_seed.dart';
import 'data/note_lock.dart';
import 'data/store.dart';
import 'sync/sync_engine.dart';

Future<void> main() async {
  if (benchEnabled) {
    await runBench(initialize: _initialize, launch: _launch);
    return;
  }
  await _initialize();
  final store = await NotesStore.open(await openNotesDatabase());
  _launch(store);
}

Future<void> _initialize() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    // Keep decoded, off-screen photos from filling the default 100 MiB cache.
    PaintingBinding.instance.imageCache.maximumSizeBytes = 32 * 1024 * 1024;
  }
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
}

void _launch(NotesStore store) {
  final sync = SyncEngine(
    store,
    purgeExpiredTrash: () => SchedulerBinding.instance.scheduleTask<void>(
      store.purgeExpiredTrash,
      Priority.idle,
      debugLabel: 'Raynotes trash retention',
    ),
  );
  // Uses the platform's own AES and PBKDF2 where it has them.
  FlutterCryptography.enable();
  runApp(
    RaynotesApp(
      store: store,
      sync: sync,
      locker: NoteLocker(),
      androidEntries: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
    ),
  );
  unawaited(_startAfterFirstFrame(store, sync));
}

Future<void> _startAfterFirstFrame(NotesStore store, SyncEngine sync) async {
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  final scheduler = SchedulerBinding.instance;
  unawaited(
    scheduler
        .scheduleTask<Future<void>>(
          () => LiquidGlassWidgets.initialize(warmUpDrawWhenIdle: true),
          Priority.idle,
          debugLabel: 'Raynotes shader warm-up',
        )
        .then((warmUp) => warmUp),
  );
  final start = await scheduler.scheduleTask<Future<void>>(
    () {
      if (!benchEnabled && demoMode) return seedDemoNotes(store).then((_) => sync.start());
      return sync.start();
    },
    Priority.idle,
    debugLabel: 'Raynotes sync startup',
  );
  await start;
}
