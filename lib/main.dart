import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'data/database.dart';
import 'data/demo_seed.dart';
import 'data/store.dart';
import 'sync/sync_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final store = await NotesStore.open(await openNotesDatabase());
  await seedDemoNotes(store);
  final sync = SyncEngine(store);
  runApp(RaynotesApp(store: store, sync: sync));
  sync.start();
}
