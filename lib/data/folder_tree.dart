import 'models.dart';

typedef FolderRow = ({Folder folder, int depth});

/// An outline of live folders, in the input's sibling order.
class FolderTree {
  FolderTree(Iterable<Folder> folders)
    : _folders = {
        for (final folder in folders)
          if (!folder.removed) folder.id: folder,
      } {
    final parents = <String, String>{
      for (final folder in _folders.values)
        if (_folders.containsKey(folder.parentId)) folder.id: folder.parentId!,
    };
    // Offline moves can form a cycle when they sync. Break it at the lowest id
    // on every device, without rewriting the underlying records.
    final visited = <String>{};
    for (final id in parents.keys.toList()) {
      final path = <String>{};
      String? current = id;
      while (current != null && !visited.contains(current)) {
        if (!path.add(current)) {
          var root = current;
          for (var next = parents[current]!; next != current; next = parents[next]!) {
            if (next.compareTo(root) < 0) root = next;
          }
          parents.remove(root);
          break;
        }
        current = parents[current];
      }
      visited.addAll(path);
    }
    for (final folder in _folders.values) {
      (_children[parents[folder.id]] ??= []).add(folder);
    }
  }

  final Map<String, Folder> _folders;
  final _children = <String?, List<Folder>>{};

  Folder? operator [](String id) => _folders[id];

  bool hasChildren(String id) => _children.containsKey(id);

  /// Checks the stored ancestry, including edges omitted by the outline.
  bool canMove(String id, String? target) {
    if (!_folders.containsKey(id)) return false;
    if (target != null && !_folders.containsKey(target)) return false;
    final visited = {id};
    for (var ancestor = target; ancestor != null; ancestor = _folders[ancestor]?.parentId) {
      if (!visited.add(ancestor)) return false;
    }
    return true;
  }

  Set<String> subtreeIds(String id) => {
    if (_folders.containsKey(id)) id,
    for (final row in _rows(id, const {})) row.folder.id,
  };

  Iterable<FolderRow> rows({Set<String> collapsed = const {}}) => _rows(null, collapsed);

  Iterable<FolderRow> _rows(String? parent, Set<String> collapsed) sync* {
    final stack = <FolderRow>[
      for (final folder in (_children[parent] ?? const <Folder>[]).reversed)
        (folder: folder, depth: 0),
    ];
    while (stack.isNotEmpty) {
      final row = stack.removeLast();
      yield row;
      if (collapsed.contains(row.folder.id)) continue;
      for (final child in (_children[row.folder.id] ?? const <Folder>[]).reversed) {
        stack.add((folder: child, depth: row.depth + 1));
      }
    }
  }
}
