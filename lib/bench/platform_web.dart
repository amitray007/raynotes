import 'dart:js_interop';

import 'package:sembast_web/sembast_web.dart';

Future<Database> openBenchDatabase() => databaseFactoryWeb.openDatabase('raynotes-bench');

@JS('performance.memory')
external _Memory? get _memory;

extension type _Memory(JSObject _) implements JSObject {
  external int get usedJSHeapSize;
  external int get totalJSHeapSize;
  external int get jsHeapSizeLimit;
}

@JS('performance.now')
external double _performanceNow();

int frameClockMicros() => (_performanceNow() * 1000).toInt();

@JS('performance.mark')
external void _performanceMark(String name);

Map<String, int> memoryBytes() {
  final memory = _memory;
  return {
    if (memory != null) ...{
      'usedJsHeap': memory.usedJSHeapSize,
      'totalJsHeap': memory.totalJSHeapSize,
      'jsHeapLimit': memory.jsHeapSizeLimit,
    },
  };
}

void mark(String name) => _performanceMark('raynotes-bench:$name');
