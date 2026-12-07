import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cryptography_flutter/cryptography_flutter.dart';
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
  await seedDemoNotes(store);
  _launch(store);
}

Future<void> _initialize() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await LiquidGlassWidgets.initialize();
}

void _launch(NotesStore store) {
  final sync = SyncEngine(store);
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
  sync.start();
}
