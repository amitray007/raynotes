enum SyncKind { note, folder, lock }

const notePasswordSyncKey = SyncKey(SyncKind.lock, 'password-check');

/// Identifies one synced record, written as `note/<id>` or `folder/<id>`.
class SyncKey {
  const SyncKey(this.kind, this.id);

  factory SyncKey.parse(String value) {
    final slash = value.indexOf('/');
    return SyncKey(SyncKind.values.byName(value.substring(0, slash)), value.substring(slash + 1));
  }

  final SyncKind kind;
  final String id;

  @override
  String toString() => '${kind.name}/$id';

  @override
  bool operator ==(Object other) => other is SyncKey && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

/// One record as it travels between a device and the sync backend.
class SyncRecord {
  const SyncRecord({
    required this.key,
    required this.updatedAt,
    required this.data,
    this.unlockBase,
  });

  factory SyncRecord.fromJson(Map<String, Object?> json) => SyncRecord(
    key: SyncKey.parse(json['key'] as String),
    updatedAt: json['updatedAt'] as int,
    data: Map<String, Object?>.from(json['data'] as Map),
  );

  final SyncKey key;
  final int updatedAt;
  final Map<String, Object?> data;
  final String? unlockBase;

  Map<String, Object?> toJson() => {
    'key': key.toString(),
    'updatedAt': updatedAt,
    'data': data,
    'unlockBase': ?unlockBase,
  };
}

/// Ids to reconcile together after the last page of a sync pull.
class ChangedFolders {
  final parents = <String>{};
  final trashRoots = <String>{};

  void include(SyncRecord record) {
    if (record.key.kind == SyncKind.folder) {
      parents.add(record.key.id);
      trashRoots.add(record.key.id);
      if (record.data['parentId'] case final String parent) parents.add(parent);
    } else if (record.data['folderId'] case final String folder) {
      parents.add(folder);
    }
    if (record.data['trashRootId'] case final String root) trashRoots.add(root);
  }
}
