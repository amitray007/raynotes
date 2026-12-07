import 'dart:developer';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

Future<Database> openBenchDatabase() async {
  final directory = await getApplicationSupportDirectory();
  return databaseFactoryIo.openDatabase('${directory.path}/raynotes-bench.db');
}

Map<String, int> memoryBytes() => {'rss': ProcessInfo.currentRss};

int frameClockMicros() => Timeline.now;

void mark(String name) {}
