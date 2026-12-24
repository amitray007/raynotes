import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'step.dart';
import 'world.dart';

/// Runs step lists, and cuts a failing one down to the steps that matter.
class SyncSimulation {
  SyncSimulation(this._server);

  final String _server;
  static final _session = DateTime.now().microsecondsSinceEpoch;
  static int _trials = 0;
  static const _stepsPerRun = 16;

  Future<RuleBroken?> run(List<Step> steps) async {
    final directory = await Directory.systemTemp.createTemp('raynotes-sim-');
    final world = World(_server, 'trial-$_session-${_trials++}', directory);
    await world.open();
    try {
      await world.run(steps);
      await world.settleAndCheck();
      return null;
    } on RuleBroken catch (broken) {
      return broken;
    } finally {
      await world.close();
      await directory.delete(recursive: true);
    }
  }

  Future<void> expectRulesHold(List<Step> steps) async {
    final broken = await run(steps);
    if (broken != null) fail(_report(steps, broken));
  }

  /// Draws [runs] random step lists. Reports every rule that broke, each with its shortest steps.
  Future<void> explore({
    required int seed,
    required int runs,
    Set<String> without = const {},
  }) async {
    final reports = <String, String>{};
    for (var i = 0; i < runs; i++) {
      final steps = StepGenerator(seed * 1000003 + i, without: without).run(_stepsPerRun);
      final broken = await run(steps);
      if (broken == null) continue;
      final (shortest, reason) = await _shrink(steps, broken);
      reports.putIfAbsent(shortest.join('; '), () => _report(shortest, reason));
    }
    if (reports.isNotEmpty) fail(reports.values.join('\n\n'));
  }

  Future<(List<Step>, RuleBroken)> _shrink(List<Step> steps, RuleBroken broken) async {
    var best = steps;
    var reason = broken;
    Future<bool> stillFails(List<Step> candidate) async {
      final result = await run(candidate);
      if (result?.rule != broken.rule) return false;
      best = candidate;
      reason = result!;
      return true;
    }

    for (var size = best.length ~/ 2; size > 0; size = size > 1 ? size ~/ 2 : 0) {
      for (var start = 0; start < best.length;) {
        final candidate = [...best.take(start), ...best.skip(start + size)];
        if (!await stillFails(candidate)) start += size;
      }
    }
    for (var i = 0; i < best.length; i++) {
      for (final simpler in best[i].simpler.toList()) {
        if (await stillFails([...best.take(i), simpler, ...best.skip(i + 1)])) break;
      }
    }
    return (best, reason);
  }

  String _report(List<Step> steps, RuleBroken broken) =>
      '$broken\n'
      '  steps: ${steps.join('; ')}\n'
      "  replay: RAYNOTES_SIM_STEPS='${steps.join('; ')}' "
      'flutter test test/integration/sync_simulation_test.dart';
}
