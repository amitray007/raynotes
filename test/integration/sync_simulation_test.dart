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

  final runs = int.parse(_environment['RAYNOTES_SIM_RUNS'] ?? '100');
  final seed = int.parse(_environment['RAYNOTES_SIM_SEED'] ?? '1');
  final without = _environment['RAYNOTES_SIM_WITHOUT']?.split(',').toSet() ?? const <String>{};
  test(
    '$runs random runs from seed $seed keep every sync rule',
    () => simulation.explore(seed: seed, runs: runs, without: without),
    skip: _skip,
    timeout: Timeout.none,
  );
}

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
  'the password changes while another device unlocks and edits a note':
      'A setPassword; A create; A lock 0; A sync; B sync; A unlock 0; A edit 0; A sync; '
      'B changePassword; B sync',
  'two devices edit a note at the same time':
      'C clockAhead; C create; C sync; A sync; B sync; A edit 0; B edit 0',
  'a locked note is deleted after a lost reply':
      'A setPassword; A create; A lock 0; A sync; A edit 0; A sync !disconnect@2; A purge 0',
  'a note is unlocked after a lost reply':
      'A setPassword; A create; A lock 0; A sync; A edit 0; A sync !disconnect@2; A unlock 0',
  'the password changes after a lost reply':
      'A setPassword; A create; A lock 0; A sync; A edit 0; A sync !disconnect@2; '
      'A changePassword',
  'the password changes again after a lost reply':
      'A setPassword; A create; A lock 0; A sync; A changePassword; A sync !disconnect@3; '
      'A changePassword',
  'the password changes, then a note is unlocked and locked again':
      'A setPassword; A create; A lock 0; A sync; A changePassword; A unlock 0; A lock 0',
  'the first password is changed before its first sync':
      'A create; A sync; B sync; A setPassword; A lock 0; A changePassword; B edit 0; '
      'B sync',
  'the app is killed while it switches servers': 'A create; A sync; A switchServer !killAtCommit@2',
  'the device that deleted a locked note switches servers last':
      'A setPassword; A create; A lock 0; A sync; B sync; B switchServer; '
      'A purge 0; A sync',
  'a locked note is deleted while its last edit uploads':
      'A setPassword; A create; A lock 0; A sync; A edit 0; A sync !meanwhile@2(A purge 0)',
  'the password changes before the device moves to a server with the old one':
      'A setPassword; A create; A lock 0; A sync; B sync; B switchServer; A changePassword; '
      'A sync',
  'a locked note is deleted before the device moves to a server with an older edit':
      'B setPassword; B create; B lock 0; B sync; C sync; C edit 0; C sync; C purge 0; '
      'B switchServer',
  'a note is unlocked before the device moves to a server with an older edit':
      'B setPassword; B create; B lock 0; B sync; C sync; B switchServer; C edit 0; C sync; '
      'C unlock 0',
  'a new password meets a photo that another device added on the new server':
      'A setPassword; A create; A lock 0; A sync; B sync; C sync; B attach 0 0; C changePassword; '
      'B switchServer; C sync',
  'a deleted note is edited elsewhere before the 30-day cleanup':
      'A create; A sync; B sync; A trash 0; A sync; B edit 0; A waitDays 31; A sync',
};
