import 'dart:collection';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';

/// [Document] represents an AppFlowy Editor document structure.
///
/// It stores the root of the document.
///
/// **DO NOT** directly mutate the properties of a [Document] object.
///
class Document {
  Document({
    required this.root,
  });

  /// Constructs a [Document] from a JSON strcuture.
  ///
  /// _Example of a [Document] in JSON format:_
  /// ```
  /// {
  ///   'document': {
  ///     'type': 'page',
  ///     'children': [
  ///       {
  ///         'type': 'paragraph',
  ///         'data': {
  ///           'delta': [
  ///             { 'insert': 'Welcome ' },
  ///             { 'insert': 'to ' },
  ///             { 'insert': 'AppFlowy!' }
  ///           ]
  ///         }
  ///       }
  ///     ]
  ///   }
  /// }
  /// ```
  ///
  factory Document.fromJson(Map<String, dynamic> json) {
    assert(json['document'] is Map);

    final document = Map<String, Object>.from(json['document'] as Map);
    final root = Node.fromJson(document);

    return Document(root: root);
  }

  /// Creates a blank [Document] containing an empty root [Node].
  ///
  /// If [withInitialText] is true, the document will contain an empty
  /// paragraph [Node].
  ///
  factory Document.blank({bool withInitialText = false}) {
    final root = Node(
      type: 'page',
      children: withInitialText ? [paragraphNode()] : [],
    );

    return Document(
      root: root,
    );
  }

  /// The root [Node] of the [Document]
  final Node root;

  final _detachedNodes = <Node>{};
  bool _deferDisposal = false;

  /// First node of the document.
  Node? get first => root.children.firstOrNull;

  /// Last node of the document.
  Node? get last {
    Node? current = root.children.lastOrNull;
    while (current != null && current.children.isNotEmpty) {
      current = current.children.last;
    }

    return current;
  }

  /// Must call this method when the [Document] is no longer needed.
  void dispose() {
    _disposeSubtree(root);
  }

  void _disposeSubtree(Node root) {
    final nodes = NodeIterator(document: this, startNode: root);
    while (nodes.moveNext()) {
      nodes.current.dispose();
    }
  }

  /// Give a transaction time to reinsert a node that it moves.
  @internal
  T deferNodeDisposal<T>(T Function() edit) {
    if (_deferDisposal) {
      return edit();
    }
    _deferDisposal = true;
    try {
      return edit();
    } finally {
      _deferDisposal = false;
      for (final node in _detachedNodes) {
        if (node.parent == null && !node.isDisposed) {
          _disposeSubtree(node);
        }
      }
      _detachedNodes.clear();
    }
  }

  /// Returns the node at the given [path].
  Node? nodeAtPath(Path path) {
    return root.childAtPath(path);
  }

  /// Whether [node] is live and attached to this document.
  bool isNodeAttached(Node node) {
    Node? ancestor = node;
    while (ancestor != null && !ancestor.isDisposed) {
      if (identical(ancestor, root)) return true;
      if (ancestor.list == null) return false;
      ancestor = ancestor.parent;
    }
    return false;
  }

  /// Inserts a [Node]s at the given [Path].
  bool insert(Path path, Iterable<Node> nodes) {
    if (path.isEmpty || nodes.isEmpty) {
      return false;
    }

    final target = nodeAtPath(path);
    if (target != null) {
      for (final node in nodes) {
        final entry = _nodeForInsert(node, target.parent!);
        if (entry != null && !identical(entry, target)) {
          target.insertBefore(entry);
        }
      }

      return true;
    }

    final parent = nodeAtPath(path.parent);
    if (parent != null) {
      for (var i = 0; i < nodes.length; i++) {
        final entry = _nodeForInsert(nodes.elementAt(i), parent);
        if (entry != null) {
          parent.insert(entry, index: path.last + i);
        }
      }

      return true;
    }

    return false;
  }

  Node? _nodeForInsert(Node node, Node parent) {
    if (!node.isDisposed) {
      return node;
    }
    // History can insert the same node more than once. Move its live copy.
    final nodes = NodeIterator(document: this, startNode: root);
    while (nodes.moveNext()) {
      final live = nodes.current;
      if (live.id != node.id) continue;
      for (Node? ancestor = parent; ancestor != null; ancestor = ancestor.parent) {
        if (identical(ancestor, live)) return null;
      }
      return live;
    }
    // Undo can move a node restored earlier from a disposed history entry.
    for (final detached in _detachedNodes) {
      if (detached.id == node.id && detached.parent == null && !detached.isDisposed) {
        return detached;
      }
    }
    return node.copyWith(id: node.id, preserveChildIds: true);
  }

  /// Deletes the [Node]s at the given [Path].
  bool delete(Path path, [int length = 1]) => removeNodes(path, length).isNotEmpty;

  /// Return the nodes removed from this path so history can restore their contents.
  @internal
  List<Node> removeNodes(Path path, int length) {
    if (path.isEmpty || length <= 0) {
      return [];
    }
    var target = nodeAtPath(path);
    final removed = <Node>[];
    while (target != null && length > 0) {
      final next = target.next;
      target.unlink();
      removed.add(target);
      if (_deferDisposal) {
        _detachedNodes.add(target);
      } else {
        _disposeSubtree(target);
      }
      target = next;
      length--;
    }

    return removed;
  }

  /// Updates the [Node] at the given [Path]
  bool update(Path path, Attributes attributes) {
    // if the path is empty, it means the root node.
    if (path.isEmpty) {
      root.updateAttributes(attributes);

      return true;
    }
    final target = nodeAtPath(path);
    if (target == null) {
      return false;
    }
    target.updateAttributes(attributes);

    return true;
  }

  /// Updates the [Node] type at the given [Path] while preserving its id,
  /// children, external values, and temporary metadata.
  bool updateNodeType(Path path, String type, Attributes attributes) {
    if (path.isEmpty) {
      return false;
    }

    final target = nodeAtPath(path);
    final parent = target?.parent;
    if (target == null || parent == null) {
      return false;
    }

    final index = path.last;
    final replacement = Node(
      type: type,
      id: target.id,
      attributes: {...attributes},
      children: target.children.toList(growable: false),
    )
      ..externalValues = target.externalValues
      ..extraInfos = target.extraInfos;

    target.unlink();
    parent.insert(replacement, index: index);
    target.dispose();

    return true;
  }

  /// Updates the [Node] with [Delta] at the given [Path]
  bool updateText(Path path, Delta delta) {
    if (path.isEmpty) {
      return false;
    }
    final target = nodeAtPath(path);
    final targetDelta = target?.delta;
    if (target == null || targetDelta == null) {
      return false;
    }

    target.updateAttributes({'delta': targetDelta.compose(delta).toJson()});

    return true;
  }

  /// Returns whether the root [Node] does not contain
  /// any text.
  ///
  bool get isEmpty {
    if (root.children.isEmpty) {
      return true;
    }

    if (root.children.length > 1) {
      return false;
    }

    final node = root.children.first;
    final delta = node.delta;
    if (delta != null && (delta.isEmpty || delta.toPlainText().isEmpty)) {
      return true;
    }

    return false;
  }

  /// Encodes the [Document] into a JSON structure.
  ///
  Map<String, Object> toJson() {
    return {
      'document': root.toJson(),
    };
  }

  Document deepCopy() {
    return Document.fromJson(toJson());
  }
}
