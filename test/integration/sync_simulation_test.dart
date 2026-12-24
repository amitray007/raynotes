// Runs three simulated devices with the real sync engine against the real Worker code.
// Start the Worker with `bun test/sim/server.ts` in worker/, then:
//
//   RAYNOTES_SIM_URL=http://127.0.0.1:8788 flutter test test/integration/sync_simulation_test.dart
//
// RAYNOTES_SIM_RUNS and RAYNOTES_SIM_SEED choose the random runs. RAYNOTES_SIM_WITHOUT names the
// step and fault kinds to leave out.
// RAYNOTES_SIM_STEPS replays one run per line: 'A create; A sync !disconnect@4'.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/sync_simulation/runner.dart';
import '../support/sync_simulation/step.dart';

final _environment = Platform.environment;
final _url = _environment['RAYNOTES_SIM_URL'];
final Object _skip = _url == null ? 'Set RAYNOTES_SIM_URL to run the sync simulation' : false;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final simulation = SyncSimulation(_url ?? '');

  if (_environment['RAYNOTES_SIM_STEPS'] case final steps?) {
    for (final run in steps.trim().split('\n')) {
      test(run, () => simulation.expectRulesHold(parseSteps(run)), skip: _skip);
    }
    return;
  }

  group('every rule holds when', () {
    for (final MapEntry(key: name, value: steps) in _healthy.entries) {
      test(name, () => simulation.expectRulesHold(parseSteps(steps)));
    }
  }, skip: _skip);

  // Each of these fails its rule today. When a fix lands, move its line to _healthy.
  group('known bug:', () {
    for (final (:name, :rule, :steps) in _knownBugs) {
      test(name, () async {
        final broken = await simulation.run(parseSteps(steps));
        expect(
          broken?.rule,
          rule,
          reason: 'Fixed? Then move its steps to _healthy. It got: $broken',
        );
      });
    }
  }, skip: _skip);

  final runs = int.parse(_environment['RAYNOTES_SIM_RUNS'] ?? '100');
  final seed = int.parse(_environment['RAYNOTES_SIM_SEED'] ?? '1');
  final without = _environment['RAYNOTES_SIM_WITHOUT']?.split(',').toSet() ?? _knownBugTriggers;
  test(
    '$runs random runs from seed $seed keep every sync rule',
    () => simulation.explore(seed: seed, runs: runs, without: without),
    skip: _skip,
    timeout: Timeout.none,
  );
}

/// Leaves the known bugs out of the random runs, so that a new one stands out. Set
/// RAYNOTES_SIM_WITHOUT to an empty string to search with everything.
const _knownBugTriggers = {
  'clockAhead',
  'switchServer',
  'waitDays',
  'changePassword',
  'disconnect',
  'killApp',
};

const _healthy = {
  'an edit goes from one device to the others': 'A create; A sync; B sync; B edit 0; B sync',
  'the later of two offline edits wins': 'A create; A sync; B sync; A edit 0; B edit 0; B sync',
  'the user types while a sync runs': 'A create; A sync; A edit 0; A sync !meanwhile@2(A edit 0)',
  'the user types while an older remote version arrives':
      'A create; A sync; B sync; B edit 0; B sync; A sync !meanwhile@2(A edit 0)',
  'every reply to an upload is lost': 'A create; A sync !disconnect@2; A edit 0',
  'the app is killed after an upload': 'A create; A edit 0; A sync !killApp@2',
  'the app is killed while it stores remote notes':
      'A create; A create; A sync; B sync !killAtCommit@2',
  'the network repeats uploads, some of them late':
      'A create; A sync !repeat@2; A edit 0; A sync !repeatLate@2; B sync; B edit 0; B sync',
  'the server crashes during an upload':
      'A create; A create; A sync !serverCrash@2/3; A edit 1; A sync !serverCrashLate@2/5',
  'a deleted note meets an older offline edit':
      'A create; A sync; B sync; B edit 0; A purge 0; A sync; B sync',
  'a photo is added, removed, and cleaned up':
      'A create; A attach 0 0; A sync; B sync; A detach 0; A sync; A collectGarbage; '
      'A waitDays 8; A collectGarbage; A waitDays 2; A collectGarbage; B sync; '
      'A attach 0 0; A collectGarbage; A sync',
  'a photo stays in a note for weeks':
      'A create; A attach 0 0; A sync; B sync; A collectGarbage; A waitDays 8; '
      'A create; A sync; A collectGarbage; A waitDays 2; A collectGarbage',
  'a clear edit meets a note that another device locked':
      'A create; A sync; B sync; A setPassword; A lock 0; A sync; B edit 0; B sync',
  'a folder is deleted while another device adds a note to it':
      'A createFolder; A create; A sync; B sync; A trashFolder 0; B move 0 0; A sync; B sync; '
      'A purgeFolder 0; A sync',
  'two devices nest two folders in each other':
      'A createFolder; A createFolder; A sync; B sync; A nestFolder 0 1; B nestFolder 1 0; '
      'A sync; B sync',
  'two devices create a password while offline':
      'A create; B create; A setPassword; B setPassword; A lock 0; B lock 1; A sync; B sync',
  'the password changes with several locked notes':
      'A setPassword; A create; A create; A lock 0; A lock 1; A sync; B sync; '
      'A changePassword; A sync; B sync; B edit 0; B sync',
  'the server crashes while the password changes':
      'A setPassword; A create; A lock 0; A sync; A changePassword; '
      'A sync !serverCrash@3/4; A sync',
  'a locked note is edited elsewhere during a password change':
      'A setPassword; A create; A lock 0; A sync; B sync; B edit 0; A changePassword; '
      'B sync; A sync',
};

const _knownBugs = [
  (
    name: 'a password change replaces newer text of a note that another device unlocked',
    rule: 'typed-content-kept',
    steps:
        'A setPassword; A create; A lock 0; A sync; B sync; A unlock 0; A edit 0; A sync; '
        'B changePassword; B sync',
  ),
  (
    name: 'two edits with the same time stay different on each device',
    rule: 'same-notes-everywhere',
    steps: 'C clockAhead; C create; C sync; A sync; B sync; A edit 0; B edit 0',
  ),
  (
    name: 'a deleted locked note comes back after a lost reply',
    rule: 'deleted-note-stays-deleted',
    steps: 'A setPassword; A create; A lock 0; A sync; A edit 0; A sync !disconnect@2; A purge 0',
  ),
  (
    name: 'an unlocked note locks itself again after a lost reply',
    rule: 'newest-version-wins',
    steps: 'A setPassword; A create; A lock 0; A sync; A edit 0; A sync !disconnect@2; A unlock 0',
  ),
  (
    name: 'a password change is undone after a lost reply',
    rule: 'newest-version-wins',
    steps:
        'A setPassword; A create; A lock 0; A sync; A edit 0; A sync !disconnect@2; '
        'A changePassword',
  ),
  (
    name: 'a second password change is undone when the reply to the first was lost',
    rule: 'newest-version-wins',
    steps:
        'A setPassword; A create; A lock 0; A sync; A changePassword; A sync !disconnect@3; '
        'A changePassword',
  ),
  (
    name: 'a password change is undone when a note was unlocked and locked again',
    rule: 'newest-version-wins',
    steps: 'A setPassword; A create; A lock 0; A sync; A changePassword; A unlock 0; A lock 0',
  ),
  (
    name: 'sync stops for good when the first password was changed before its first sync',
    rule: 'sync-finishes',
    steps:
        'A create; A sync; B sync; A setPassword; A lock 0; A changePassword; B edit 0; '
        'B sync',
  ),
  (
    name: 'notes never reach a new server when the app closes while it switches',
    rule: 'same-notes-everywhere',
    steps: 'A create; A sync; A switchServer !killAtCommit@2',
  ),
  (
    name: 'a locked note comes back when its device switches servers last',
    rule: 'deleted-note-stays-deleted',
    steps:
        'A setPassword; A create; A lock 0; A sync; B sync; B switchServer; '
        'A purge 0; A sync',
  ),
  (
    name: 'the 30-day cleanup deletes a note that was edited after its deletion',
    rule: 'edited-note-survives-expiry',
    steps: 'A create; A sync; B sync; A trash 0; A sync; B edit 0; A waitDays 31; A sync',
  ),
];
