import 'dart:convert';
import 'dart:math';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

// Seeded editor fuzz: random edits, then undo all and redo all.
// Each local transaction is also replayed on a second editor as a remote one.
const _seeds = int.fromEnvironment('FUZZ_SEEDS', defaultValue: 200);
const _firstSeed = int.fromEnvironment('FUZZ_FIRST_SEED');
const _skipEdits = String.fromEnvironment('FUZZ_SKIP_EDITS');
const _verbose = bool.fromEnvironment('FUZZ_VERBOSE');
const _editKinds = 17;
const _trace = _verbose && _seeds == 1;

String _summary(Node node) {
  final text = node.delta?.toPlainText();
  final label = text == null ? node.type : "'$text'#${node.id}";
  if (node.children.isEmpty) return label;
  return '$label[${node.children.map(_summary).join(', ')}]';
}

String _opsSummary(String raw) => (jsonDecode(raw) as List)
    .map((op) {
      final map = op as Map<String, dynamic>;
      final nodes = (map['nodes'] as List?)?.map((n) => (n as Map)['type']).join('+');
      return '${map['op']}${map['path']}${nodes == null ? '' : ' $nodes'}';
    })
    .join(', ');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('random edits survive undo all, redo all, and remote replay', () async {
    final skip = _skipEdits.isEmpty ? <int>{} : _skipEdits.split(',').map(int.parse).toSet();
    final failures = <String>[];
    for (var seed = _firstSeed; seed < _firstSeed + _seeds; seed++) {
      final failure = await _run(seed, skip);
      if (_verbose) debugPrint('FUZZ seed=$seed ${failure ?? 'OK'}');
      if (failure != null) failures.add('seed $seed: $failure');
    }
    expect(
      failures,
      isEmpty,
      reason: '${_seeds - failures.length}/$_seeds seeds passed.\n${failures.take(8).join('\n')}',
    );
  });
}

Future<String?> _run(int seed, Set<int> skip) async {
  final random = Random(seed);
  final reported = <String>[];
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) => reported.add(details.exceptionAsString());
  final local = EditorState(document: _startDocument())..disableSealTimer = true;
  final remote = EditorState(document: _startDocument())..disableSealTimer = true;
  final edits = <int>[];
  var phase = 'edit';
  var recording = true;
  final outgoing = <String>[];
  final subscription = local.transactionStream.listen((event) {
    final (time, transaction, _) = event;
    if (recording && time == TransactionTime.after && transaction.operations.isNotEmpty) {
      outgoing.add(jsonEncode(transaction.operations.map((op) => op.toJson()).toList()));
    }
  });
  String? failure;
  try {
    final start = jsonEncode(local.document.toJson());
    for (var i = 0; i < 12; i++) {
      var edit = random.nextInt(_editKinds);
      while (skip.contains(edit)) {
        edit = random.nextInt(_editKinds);
      }
      edits.add(edit);
      final before = outgoing.length;
      await _applyEdit(local, random, edit, 's${edits.length}');
      await Future<void>.delayed(Duration.zero);
      _checkTree(local.document);
      final seal = random.nextInt(3) == 0;
      if (seal) _sealLast(local);
      if (_trace) {
        debugPrint(
          'EDIT $edit seal=$seal ops=${outgoing.skip(before).map(_opsSummary).join(' | ')}',
        );
        debugPrint('  doc ${_summary(local.document.root)}');
      }
    }
    final end = jsonEncode(local.document.toJson());

    phase = 'remote replay';
    recording = false;
    for (final raw in outgoing) {
      final transaction = remote.transaction;
      for (final op in jsonDecode(raw) as List) {
        transaction.add(_operationFromJson(op as Map<String, dynamic>), transform: false);
      }
      await remote.apply(transaction, isRemote: true);
    }
    _checkTree(remote.document);
    _same(remote.document, end, 'remote replay');

    phase = 'undo all';
    var guard = 0;
    while (local.undoManager.undoStack.isEmpty == false && guard++ < 200) {
      local.undoManager.undo();
      await Future<void>.delayed(Duration.zero);
      if (_trace) debugPrint('UNDO doc ${_summary(local.document.root)}');
      _checkTree(local.document);
    }
    _same(local.document, start, 'undo all');

    phase = 'redo all';
    guard = 0;
    while (local.undoManager.redoStack.isEmpty == false && guard++ < 200) {
      local.undoManager.redo();
      await Future<void>.delayed(Duration.zero);
      if (_trace) debugPrint('REDO doc ${_summary(local.document.root)}');
      _checkTree(local.document);
    }
    _same(local.document, end, 'redo all');
  } catch (error) {
    failure = _seeds <= 5 ? '$error' : _first('$error');
  } finally {
    try {
      await subscription.cancel();
      for (final editor in [local, remote]) {
        try {
          editor.dispose();
        } catch (error) {
          reported.add('Disposal: $error');
        }
      }
    } finally {
      FlutterError.onError = previousOnError;
    }
  }

  final sequence = edits.join(',');
  if (failure != null) {
    final reportedText = reported.isEmpty ? '' : ' (reported: ${_first(reported.first)})';
    return '$phase, edits $sequence: $failure$reportedText';
  }
  if (reported.isNotEmpty) {
    return 'reported error, edits $sequence: ${_first(reported.first)}';
  }
  return null;
}

String _first(String text) {
  final line = text.trim().split('\n').first;
  return line.length > 160 ? line.substring(0, 160) : line;
}

void _same(Document document, String expected, String label) {
  final actual = jsonEncode(document.toJson());
  if (actual != expected) {
    throw StateError('$label mismatch\n  want $expected\n  got  $actual');
  }
}

void _sealLast(EditorState state) {
  final stack = state.undoManager.undoStack;
  if (!stack.isEmpty && !stack.last.sealed) stack.last.seal();
}

Document _startDocument() {
  final document = Document.blank();
  document.insert(
    [0],
    [
      paragraphNode(
        text: 'alpha',
        children: [paragraphNode(text: 'nested')],
      ),
      headingNode(level: 1, delta: Delta()..insert('title')),
      TableNode.fromList([
        ['a', 'b'],
        ['c', 'd'],
      ]).node,
      todoListNode(checked: false, delta: Delta()..insert('todo')),
      paragraphNode(text: 'omega'),
    ],
  );
  return document;
}

Operation _operationFromJson(Map<String, dynamic> json) {
  final path = (json['path'] as List).cast<int>().toList();
  Map<String, dynamic> map(Object? value) => Map<String, dynamic>.from(value as Map? ?? {});
  List<Node> nodes() => (json['nodes'] as List)
      .map((n) => Node.fromJson(Map<String, Object>.from(n as Map)))
      .toList();
  return switch (json['op']) {
    'insert' => InsertOperation(path, nodes()),
    'delete' => DeleteOperation(path, nodes()),
    'update' => UpdateOperation(path, map(json['attributes']), map(json['oldAttributes'])),
    'update_text' => UpdateTextOperation(
      path,
      Delta.fromJson(json['delta'] as List),
      Delta.fromJson(json['inverted'] as List),
    ),
    // Document JSON does not carry node IDs, so replay type changes by path.
    'update_node_type' => UpdateNodeTypeOperation.fromJson({
      ...json,
      'nodeId': '',
      'path': path,
      'attributes': map(json['attributes']),
      'oldAttributes': map(json['oldAttributes']),
    }),
    final op => throw UnsupportedError('op $op'),
  };
}

void _checkTree(Document document) {
  void listener() {}
  final ids = <String>{};
  final nodes = NodeIterator(document: document, startNode: document.root);
  while (nodes.moveNext()) {
    final node = nodes.current;
    if (!ids.add(node.id)) throw StateError('duplicate node id ${node.id} at ${node.path}');
    if (node != document.root && node.parent == null) throw StateError('orphan at ${node.path}');
    node.addListener(listener);
    node.removeListener(listener);
  }
}

Future<void> _applyEdit(EditorState state, Random random, int edit, String text) async {
  final children = state.document.root.children;
  final blocks = children.where((node) => node.delta != null).toList();
  if (blocks.isEmpty) {
    await state.apply(state.transaction..insertNode([0], paragraphNode(text: text)));
    return;
  }
  final node = blocks[random.nextInt(blocks.length)];
  final transaction = state.transaction;
  switch (edit) {
    case 0: // insert a block
      transaction.insertNode([random.nextInt(children.length + 1)], paragraphNode(text: text));
    case 1: // delete a block
      if (blocks.length > 1) transaction.deleteNode(node);
    case 2: // drag a block
      transaction.moveNode([random.nextInt(children.length + 1)], node);
    case 3: // change block type
      final format = switch (random.nextInt(4)) {
        0 => headingNode(level: 2, delta: node.delta),
        1 => bulletedListNode(delta: node.delta),
        2 => todoListNode(checked: false, delta: node.delta),
        _ => paragraphNode(delta: node.delta),
      };
      transaction.updateNodeType(node, format.type, format.attributes);
    case 4: // type
      transaction.insertText(node, random.nextInt(node.delta!.length + 1), text);
    case 5: // paste two lines
      state.selection = Selection.collapsed(
        Position(path: node.path, offset: random.nextInt(node.delta!.length + 1)),
      );
      handlePastePlainText(state, '$text-1\n$text-2');
      return;
    case 6: // cut across blocks
      if (blocks.length < 2) return;
      final other = blocks[random.nextInt(blocks.length)];
      if (identical(other, node)) return;
      state.selection = Selection(
        start: Position(path: node.path, offset: min(1, node.delta!.length)),
        end: Position(path: other.path, offset: min(1, other.delta!.length)),
      );
      await deleteSelectedContent(state);
      return;
    case 7: // insert a table
      transaction.insertNode(
        node.path,
        TableNode.fromList([
          ['$text-a', '$text-b'],
          ['$text-c', '$text-d'],
        ]).node,
      );
    case 8 || 9 || 10 || 11: // table add/delete row/column
      final tables = children.where((node) => node.type == TableBlockKeys.type).toList();
      if (tables.isEmpty) return;
      final table = tables[random.nextInt(tables.length)];
      final direction = edit.isEven ? TableDirection.row : TableDirection.col;
      final limit =
          table.attributes[direction == TableDirection.row
                  ? TableBlockKeys.rowsLen
                  : TableBlockKeys.colsLen]
              as int;
      if (edit <= 9) {
        TableActions.add(table, random.nextInt(limit + 1), state, direction);
      } else {
        TableActions.delete(table, random.nextInt(limit), state, direction);
      }
      return;
    case 12: // nest or unnest a child
      if (node.children.isEmpty) {
        transaction.insertNode([...node.path, 0], paragraphNode(text: text));
      } else {
        transaction.moveNode(node.path.next, node.children.first);
      }
    case 13: // indent under the previous block
      final previous = node.previous;
      if (previous == null || previous.delta == null) return;
      transaction.moveNode([...previous.path, previous.children.length], node);
    case 14: // type in a table cell
      final tables = children.where((node) => node.type == TableBlockKeys.type).toList();
      if (tables.isEmpty) return;
      final cell = tables[random.nextInt(tables.length)].children.toList();
      final paragraph = cell[random.nextInt(cell.length)].children.firstOrNull;
      if (paragraph?.delta == null) return;
      transaction.insertText(paragraph!, 0, text);
    case 15: // two operations in one transaction: type then delete another block
      transaction.insertText(node, 0, text);
      final other = blocks[random.nextInt(blocks.length)];
      if (!identical(other, node)) transaction.deleteNode(other);
    case 16: // delete a run of blocks
      final index = random.nextInt(children.length);
      final length = 1 + random.nextInt(min(3, children.length - index));
      if (length >= children.length) return;
      transaction.deleteNodesAtPath([index], length);
  }
  if (transaction.operations.isNotEmpty) await state.apply(transaction);
}
