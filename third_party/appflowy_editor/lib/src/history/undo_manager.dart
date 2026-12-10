import 'dart:collection';

import 'package:appflowy_editor/src/core/location/selection.dart';
import 'package:appflowy_editor/src/core/transform/operation.dart';
import 'package:appflowy_editor/src/core/transform/transaction.dart';
import 'package:appflowy_editor/src/editor_state.dart';
import 'package:appflowy_editor/src/infra/log.dart';
import 'package:flutter/foundation.dart';

/// Describes the origin of a transaction for undo/redo recording.
enum TransactionSource {
  /// A normal user edit. Records to undo stack and clears redo stack
  /// when branching (new edit after undo).
  userEdit,

  /// An undo operation. Records to redo stack.
  undo,

  /// A redo operation. Records to undo stack without clearing redo stack.
  redo,

  /// Not recorded in either stack (e.g. remote or in-memory updates).
  none,
}

/// A [HistoryItem] contains list of operations committed by users.
/// If a [HistoryItem] is not sealed, operations can be added sequentially.
/// Otherwise, the operations should be added to a new [HistoryItem].
final class HistoryItem extends LinkedListEntry<HistoryItem> {
  HistoryItem();
  final List<Operation> operations = [];
  Selection? beforeSelection;
  Selection? afterSelection;
  bool _sealed = false;

  /// Seal the history item.
  /// When an item is sealed, no more operations can be added
  /// to the item.
  ///
  /// The caller should create a new [HistoryItem].
  void seal() {
    _sealed = true;
  }

  bool get sealed => _sealed;

  void add(Operation op) {
    operations.add(op);
  }

  void addAll(Iterable<Operation> iterable) {
    operations.addAll(iterable);
  }

  /// Create a new [Transaction] by inverting the operations.
  Transaction toTransaction(EditorState state) {
    final builder = Transaction(document: state.document);
    for (var i = operations.length - 1; i >= 0; i--) {
      final operation = operations[i];
      final inverted = operation.invert();
      builder.add(inverted, transform: false);
    }
    builder.afterSelection = beforeSelection;
    builder.beforeSelection = afterSelection;
    builder.selectionExtraInfo = const {};

    return builder;
  }
}

class FixedSizeStack {
  FixedSizeStack(this.maxSize);
  final _list = LinkedList<HistoryItem>();
  final int maxSize;

  void push(HistoryItem stackItem) {
    if (_list.length >= maxSize) {
      _list.remove(_list.first);
    }
    _list.add(stackItem);
  }

  HistoryItem? pop() {
    if (_list.isEmpty) {
      return null;
    }
    final last = _list.last;

    _list.remove(last);

    return last;
  }

  void clear() {
    _list.clear();
  }

  HistoryItem get last => _list.last;

  bool get isEmpty => _list.isEmpty;

  bool get isNonEmpty => _list.isNotEmpty;

  int get length => _list.length;
}

class UndoManager {
  UndoManager([int stackSize = 20])
      : undoStack = FixedSizeStack(stackSize),
        redoStack = FixedSizeStack(stackSize);
  final FixedSizeStack undoStack;
  final FixedSizeStack redoStack;
  EditorState? state;

  final _availability = ValueNotifier((canUndo: false, canRedo: false));

  ValueListenable<({bool canUndo, bool canRedo})> get availability => _availability;

  void _updateAvailability() {
    _availability.value = (
      canUndo: undoStack.isNonEmpty,
      canRedo: redoStack.isNonEmpty,
    );
  }

  void dispose() {
    state = null;
    _availability.dispose();
  }

  /// Record a transaction into the appropriate stack based on [source].
  ///
  /// Returns the [HistoryItem] that was created or updated, or null
  /// if the source is [TransactionSource.none].
  HistoryItem? record(
    Transaction transaction,
    TransactionSource source,
  ) {
    final item = switch (source) {
      TransactionSource.userEdit =>
        transaction.operations.isEmpty ? null : _recordUserEdit(transaction),
      TransactionSource.undo => _recordFromUndo(transaction),
      TransactionSource.redo => _recordFromRedo(transaction),
      TransactionSource.none => null,
    };
    if (item != null) _updateAvailability();
    return item;
  }

  HistoryItem _getOrCreateUndoItem() {
    redoStack.clear();
    if (undoStack.isNonEmpty && !undoStack.last.sealed) {
      return undoStack.last;
    }
    final item = HistoryItem();
    undoStack.push(item);
    return item;
  }

  HistoryItem _recordUserEdit(Transaction transaction) {
    if (undoStack.isNonEmpty &&
        undoStack.last.afterSelection != transaction.beforeSelection) {
      undoStack.last.seal();
    }
    final undoItem = _getOrCreateUndoItem();
    undoItem.addAll(transaction.operations);
    if (undoItem.beforeSelection == null &&
        transaction.beforeSelection != null) {
      undoItem.beforeSelection = transaction.beforeSelection;
    }
    undoItem.afterSelection = transaction.afterSelection;

    return undoItem;
  }

  /// Undo operation: push directly to redo stack.
  HistoryItem _recordFromUndo(Transaction transaction) {
    final redoItem = HistoryItem();
    redoItem.addAll(transaction.operations);
    redoItem.beforeSelection = transaction.beforeSelection;
    redoItem.afterSelection = transaction.afterSelection;
    redoStack.push(redoItem);

    return redoItem;
  }

  /// Redo operation: push directly to undo stack, sealed immediately.
  /// Does NOT clear redo stack.
  HistoryItem _recordFromRedo(Transaction transaction) {
    final undoItem = HistoryItem();
    undoItem.addAll(transaction.operations);
    undoItem.beforeSelection = transaction.beforeSelection;
    undoItem.afterSelection = transaction.afterSelection;
    undoItem.seal();
    undoStack.push(undoItem);

    return undoItem;
  }

  @Deprecated('Use record() with TransactionSource instead')
  HistoryItem getUndoHistoryItem() {
    final item = _getOrCreateUndoItem();
    _updateAvailability();
    return item;
  }

  void undo() => _replay(undoStack, TransactionSource.undo);

  void redo() => _replay(redoStack, TransactionSource.redo);

  void _replay(FixedSizeStack stack, TransactionSource source) {
    AppFlowyEditorLog.editor.debug(source.name);
    final editor = state;
    if (editor == null || editor.isDisposed || !editor.editable) return;

    final item = stack.pop();
    if (item == null) return;

    editor.service.keyboardService?.clearComposing();
    editor.apply(item.toTransaction(editor), options: ApplyOptions(source: source));
  }

  void forgetRecentUndo() {
    AppFlowyEditorLog.editor.debug('forgetRecentUndo');
    if (state != null) {
      undoStack.pop();
      _updateAvailability();
    }
  }
}
