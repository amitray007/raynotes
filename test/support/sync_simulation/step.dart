import 'dart:math';

enum FaultKind {
  /// The request never arrives.
  requestLost,

  /// The server handles the request, then its reply is lost once.
  replyLost,

  /// The server handles the request, then the device stays offline until its next sync.
  disconnect,

  /// The server handles the request, then the system kills the app.
  killApp,

  /// The app dies at its nth storage commit.
  killAtCommit,

  /// The network delivers the request twice in a row.
  repeat,

  /// The network delivers a second copy after everything else.
  repeatLate,

  /// The Worker's writer dies after its nth storage call.
  serverCrash,

  /// As [serverCrash], and that call reaches R2 after the writer has restarted.
  serverCrashLate,

  /// Another step happens while the request is on its way.
  meanwhile,
}

class Fault {
  const Fault(this.kind, this.at, {this.detail = 0, this.meanwhile});

  final FaultKind kind;

  /// Counts the requests of one sync, or the commits for [FaultKind.killAtCommit].
  final int at;
  final int detail;
  final Step? meanwhile;

  @override
  String toString() => [
    '${kind.name}@$at',
    if (detail > 0) '/$detail',
    if (meanwhile case final step?) '($step)',
  ].join();

  static Fault parse(String text) {
    final match = RegExp(r'^(\w+)@(\d+)(?:/(\d+))?(?:\((.*)\))?$').firstMatch(text)!;
    return Fault(
      FaultKind.values.byName(match[1]!),
      int.parse(match[2]!),
      detail: int.parse(match[3] ?? '0'),
      meanwhile: match[4] == null ? null : Step.parse(match[4]!),
    );
  }
}

enum StepKind {
  create(0, 3),
  edit(1, 12),
  pin(1, 1),
  trash(1, 3),
  restore(1, 2),
  purge(1, 3),
  move(2, 2),
  attach(2, 4),
  detach(1, 1),
  createFolder(0, 2),
  nestFolder(2, 1),
  trashFolder(1, 2),
  restoreFolder(1, 2),
  purgeFolder(1, 1),
  setPassword(0, 2),
  lock(1, 4),
  unlock(1, 3),
  changePassword(0, 2),
  sync(0, 24),
  collectGarbage(0, 2),
  switchServer(0, 2),

  /// Sets this device's clock one hour ahead.
  clockAhead(0, 1),
  waitDays(1, 2);

  const StepKind(this.arguments, this.weight);

  final int arguments;
  final int weight;

  bool get usesNetwork => this == sync || this == switchServer;
}

/// One event of a run. A run prints as text that [parseSteps] reads back, such as
/// `A create; A sync !disconnect@4; B edit 0`. Numbers name notes, folders or photos by age.
class Step {
  const Step(this.device, this.kind, {this.first = 0, this.second = 0, this.fault});

  final String device;
  final StepKind kind;
  final int first;
  final int second;
  final Fault? fault;

  @override
  String toString() => [
    device,
    kind.name,
    if (kind.arguments > 0) first,
    if (kind.arguments > 1) second,
    if (fault != null) '!$fault',
  ].join(' ');

  static Step parse(String text) {
    final parts = text.trim().split(' !');
    final words = parts.first.split(' ');
    return Step(
      words[0],
      StepKind.values.byName(words[1]),
      first: words.length > 2 ? int.parse(words[2]) : 0,
      second: words.length > 3 ? int.parse(words[3]) : 0,
      fault: parts.length > 1 ? Fault.parse(parts.skip(1).join(' !')) : null,
    );
  }

  /// Simpler forms to try while shrinking a failure.
  Iterable<Step> get simpler sync* {
    final current = fault;
    if (current == null) return;
    yield Step(device, kind, first: first, second: second);
    for (var at = 1; at < current.at; at++) {
      yield Step(
        device,
        kind,
        first: first,
        second: second,
        fault: Fault(current.kind, at, detail: current.detail, meanwhile: current.meanwhile),
      );
    }
  }
}

List<Step> parseSteps(String text) => [
  for (final step in text.split(';'))
    if (step.trim().isNotEmpty) Step.parse(step),
];

/// Draws one run. Each run leaves out some kinds of steps, notes and devices, because a rare order
/// of a few steps shows up sooner when the other steps are not in the way.
class StepGenerator {
  /// [without] names the step and fault kinds to leave out of every run.
  StepGenerator(int seed, {Set<String> without = const {}}) : this._(Random(seed), without);

  StepGenerator._(this._random, Set<String> without)
    : _notes = 1 + _random.nextInt(3),
      _devices = ['A', 'B', 'C'].skip(_random.nextInt(2)).toList(),
      _kinds = [
        for (final kind in StepKind.values)
          if (_always.contains(kind) || _random.nextBool() && !without.contains(kind.name)) kind,
      ],
      _faults = [
        for (final kind in FaultKind.values)
          if (_random.nextBool() && !without.contains(kind.name)) kind,
      ],
      _mayLock = !without.contains(StepKind.lock.name);

  static const _always = {StepKind.create, StepKind.edit, StepKind.sync};

  final Random _random;
  final int _notes;
  final List<String> _devices;
  final List<StepKind> _kinds;
  final List<FaultKind> _faults;
  final bool _mayLock;

  List<Step> run(int length) {
    final locked = _mayLock && _random.nextInt(3) == 0;
    final shared = locked || _random.nextBool();
    return [
      if (locked) Step(_devices.first, StepKind.setPassword),
      Step(_devices.first, StepKind.create),
      if (locked) Step(_devices.first, StepKind.lock),
      if (shared)
        for (final device in _devices) Step(device, StepKind.sync),
      for (var i = 0; i < length; i++) _step(),
    ];
  }

  Step _step({bool nested = false}) {
    final kind = _kind(nested ? _kinds.where((kind) => !kind.usesNetwork) : _kinds);
    final faulty = !nested && kind.usesNetwork && _faults.isNotEmpty && _random.nextInt(3) == 0;
    return Step(
      _devices[_random.nextInt(_devices.length)],
      kind,
      first: kind == StepKind.waitDays
          ? const [2, 8, 31][_random.nextInt(3)]
          : _random.nextInt(_notes),
      second: _random.nextInt(3),
      fault: faulty ? _fault() : null,
    );
  }

  StepKind _kind(Iterable<StepKind> from) {
    var ticket = _random.nextInt(from.fold(0, (sum, kind) => sum + kind.weight));
    return from.firstWhere((kind) => (ticket -= kind.weight) < 0);
  }

  Fault _fault() {
    final kind = _faults[_random.nextInt(_faults.length)];
    return Fault(
      kind,
      1 + _random.nextInt(kind == FaultKind.killAtCommit ? 8 : 6),
      detail: kind == FaultKind.serverCrash || kind == FaultKind.serverCrashLate
          ? 1 + _random.nextInt(8)
          : 0,
      meanwhile: kind == FaultKind.meanwhile ? _step(nested: true) : null,
    );
  }
}
