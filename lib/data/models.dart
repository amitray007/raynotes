import 'package:flutter/foundation.dart' show kIsWeb, listEquals;

import 'note_content.dart' show documentLines, firstImage;

/// A folder that groups notes. A removed folder stays as a tombstone so sync can
/// tell other devices about the removal.
class Folder {
  const Folder({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.removed = false,
    this.deletedAt,
    this.trashRootId,
    this.parentId,
    this.appearance = const FolderAppearance(),
  });

  final String id;
  final String name;
  final int createdAt;
  final int updatedAt;
  final bool removed;
  final int? deletedAt;
  final String? trashRootId;

  bool get visible => !removed && deletedAt == null;
  bool get inTrash => !removed && deletedAt != null;
  final String? parentId;
  final FolderAppearance appearance;

  Folder copyWith({
    String? name,
    int? updatedAt,
    bool? removed,
    int? Function()? deletedAt,
    String? Function()? trashRootId,
    String? Function()? parentId,
    FolderAppearance? appearance,
  }) => Folder(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    removed: removed ?? this.removed,
    deletedAt: deletedAt == null ? this.deletedAt : deletedAt(),
    trashRootId: trashRootId == null ? this.trashRootId : trashRootId(),
    parentId: parentId == null ? this.parentId : parentId(),
    appearance: appearance ?? this.appearance,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'removed': removed,
    if (deletedAt != null) 'deletedAt': deletedAt,
    if (trashRootId != null) 'trashRootId': trashRootId,
    if (parentId != null) 'parentId': parentId,
    if (appearance.icon != null) 'icon': appearance.icon,
    if (appearance.emoji != null) 'emoji': appearance.emoji,
    if (appearance.color != null) 'color': appearance.color!.name,
    if (appearance.background) 'background': true,
  };

  factory Folder.fromJson(Map<String, Object?> json) => Folder(
    id: json['id'] as String,
    name: json['name'] as String,
    createdAt: json['createdAt'] as int,
    updatedAt: json['updatedAt'] as int,
    removed: json['removed'] as bool? ?? false,
    deletedAt: json['deletedAt'] as int?,
    trashRootId: json['trashRootId'] as String?,
    parentId: json['parentId'] is String ? json['parentId'] as String : null,
    appearance: FolderAppearance(
      icon: json['icon'] is String ? json['icon'] as String : null,
      emoji: json['emoji'] is String ? json['emoji'] as String : null,
      color: FolderColor.values.asNameMap()[json['color']],
      background: json['background'] == true,
    ),
  );
}

enum FolderColor { yellow, orange, red, pink, purple, indigo, blue, cyan }

/// Uses the standard folder glyph and the app accent unless customized.
class FolderAppearance {
  const FolderAppearance({this.icon, this.emoji, this.color, this.background = false});

  final String? icon;
  final String? emoji;
  final FolderColor? color;
  final bool background;
}

/// Compares the key derivation inputs, which stay fixed across edits.
bool sameNoteLockKey(Map<String, Object?>? a, Map<String, Object?>? b) => a == null || b == null
    ? a == b
    : a['v'] == b['v'] &&
          a['kdf'] == b['kdf'] &&
          a['salt'] == b['salt'] &&
          a['iterations'] == b['iterations'];

/// The fields used by rows, sorting, and actions that only need a note id.
sealed class NoteListItem {
  String get id;
  String get folderId;
  String get title;
  String get preview;
  List<String> get tags;
  int get createdAt;
  int get editedAt;
  bool get pinned;
  bool get locked;
}

class NoteSummary implements NoteListItem {
  NoteSummary.fromJson(Map<String, Object?> json)
    : id = json['id'] as String,
      folderId = json['folderId'] as String,
      title = json['title'] as String? ?? '',
      preview = json['preview'] as String? ?? '',
      createdAt = json['createdAt'] as int,
      editedAt = json['editedAt'] as int? ?? json['updatedAt'] as int,
      pinned = json['pinned'] == true,
      locked = json['lock'] != null,
      deletedAt = json['deletedAt'] as int?,
      trashRootId = json['trashRootId'] as String?,
      tags = List<String>.unmodifiable((json['tags'] as List?)?.cast<String>() ?? const []),
      _plainText = json['lock'] != null || Note._hasDerivedText(json)
          ? null
          : json['plainText'] as String? ?? '',
      _document = json['lock'] == null ? json['document'] as Map? : null;

  @override
  final String id;
  @override
  final String folderId;
  @override
  final String title;
  @override
  final String preview;
  @override
  final int createdAt;
  @override
  final int editedAt;
  @override
  final bool pinned;
  @override
  final bool locked;
  final int? deletedAt;
  final String? trashRootId;
  @override
  final List<String> tags;
  final String? _plainText;
  final Map? _document;

  /// Search can read the stored text without decoding the full note.
  late final String searchText = locked
      ? title
      : _plainText ?? Note._documentText(_document!.cast<String, Object?>());

  // Only visible rows need to find the first photo.
  late final String? thumbnail = _document == null
      ? null
      : firstImage(_document.cast<String, Object?>());

  bool sameFields(NoteSummary other) =>
      id == other.id &&
      folderId == other.folderId &&
      title == other.title &&
      preview == other.preview &&
      createdAt == other.createdAt &&
      editedAt == other.editedAt &&
      pinned == other.pinned &&
      locked == other.locked &&
      deletedAt == other.deletedAt &&
      trashRootId == other.trashRootId &&
      identical(_document, other._document) &&
      _plainText == other._plainText &&
      listEquals(tags, other.tags);
}

/// A note. [document] holds the editor document as JSON; the other text fields
/// are derived from it so lists can display notes without reading the body.
class Note implements NoteListItem {
  const Note({
    required this.id,
    required this.folderId,
    required this.document,
    required this.title,
    required this.preview,
    required this._plainText,
    required this.tags,
    required this.createdAt,
    required this.updatedAt,
    required this.editedAt,
    this.pinned = false,
    this.deletedAt,
    this.trashRootId,
    this.purged = false,
    this.lock,
    this.readOnly = false,
    this.textSize = NoteTextSize.standard,
    this.font = NoteFont.inter,
    this.attachmentView = AttachmentView.large,
    this.mathResults = MathResults.suggest,
    this.pageBackground = PageBackground.none,
  });

  static const _derivedTextKey = '_textFromDocument';
  // Short notes keep their text ready for search. Duplicate long bodies cost much more on disk.
  static const _storedTextLimit = 1024;
  static final _derivedText = Expando<String>();

  @override
  final String id;
  @override
  final String folderId;
  final Map<String, Object?> document;
  @override
  final String title;
  @override
  final String preview;
  final String? _plainText;
  String get plainText => _plainText ?? (_derivedText[this] ??= _documentText(document));

  static String _documentText(Map<String, Object?> document) => documentLines(document).join('\n');
  @override
  final List<String> tags;
  @override
  final int createdAt;
  final int updatedAt;

  /// When the content last changed: "Date Edited". [updatedAt] also moves on
  /// pin, move and delete, because it is the sync version.
  @override
  final int editedAt;
  @override
  final bool pinned;

  /// Set while the note sits in Recently Deleted.
  final int? deletedAt;

  /// Set only when the note entered trash with a folder.
  final String? trashRootId;

  /// Permanently deleted. Kept only as a sync tombstone, with an empty document.
  final bool purged;

  /// The encrypted document of a locked note (see NoteLocker). While set,
  /// [document] holds only the title, and the text fields hold no body.
  final Map<String, Object?>? lock;

  /// Note Options: no editing until turned off.
  final bool readOnly;

  /// Note Options: the size of the text in this note.
  final NoteTextSize textSize;
  final NoteFont font;
  final AttachmentView attachmentView;
  final MathResults mathResults;
  final PageBackground pageBackground;

  @override
  bool get locked => lock != null;

  bool get inTrash => deletedAt != null && !purged;
  bool get visible => deletedAt == null && !purged;

  Note copyWith({
    String? id,
    int? createdAt,
    String? folderId,
    Map<String, Object?>? document,
    String? title,
    String? preview,
    String? plainText,
    List<String>? tags,
    int? updatedAt,
    int? editedAt,
    bool? pinned,
    int? Function()? deletedAt,
    String? Function()? trashRootId,
    bool? purged,
    Map<String, Object?>? Function()? lock,
    bool? readOnly,
    NoteTextSize? textSize,
    NoteFont? font,
    AttachmentView? attachmentView,
    MathResults? mathResults,
    PageBackground? pageBackground,
  }) => Note(
    id: id ?? this.id,
    folderId: folderId ?? this.folderId,
    document: document ?? this.document,
    title: title ?? this.title,
    preview: preview ?? this.preview,
    plainText: plainText ?? (document == null ? _plainText : this.plainText),
    tags: tags ?? this.tags,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    editedAt: editedAt ?? this.editedAt,
    pinned: pinned ?? this.pinned,
    deletedAt: deletedAt != null ? deletedAt() : this.deletedAt,
    trashRootId: trashRootId == null ? this.trashRootId : trashRootId(),
    purged: purged ?? this.purged,
    lock: lock != null ? lock() : this.lock,
    readOnly: readOnly ?? this.readOnly,
    textSize: textSize ?? this.textSize,
    font: font ?? this.font,
    attachmentView: attachmentView ?? this.attachmentView,
    mathResults: mathResults ?? this.mathResults,
    pageBackground: pageBackground ?? this.pageBackground,
  );

  Map<String, Object?> toJson() => _encode(plainText);

  Map<String, Object?> toStoredJson() {
    if (kIsWeb) return toJson();
    return _plainText == null ? _encode(null) : compactJsonForStorage(_encode(_plainText));
  }

  Map<String, Object?> _encode(String? text) => {
    'id': id,
    'folderId': folderId,
    if (trashRootId != null) 'trashRootId': trashRootId,
    'document': document,
    'title': title,
    'preview': preview,
    if (text == null) _derivedTextKey: true else 'plainText': text,
    'tags': tags,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'editedAt': editedAt,
    'pinned': pinned,
    'deletedAt': deletedAt,
    'purged': purged,
    if (lock != null) 'lock': lock,
    if (readOnly) 'readOnly': true,
    if (textSize != NoteTextSize.standard) 'textSize': textSize.name,
    if (font != NoteFont.inter) 'font': font.name,
    if (attachmentView != AttachmentView.large) 'attachmentView': attachmentView.name,
    if (mathResults != MathResults.suggest) 'mathResults': mathResults.name,
    if (pageBackground != PageBackground.none) 'pageBackground': pageBackground.name,
  };

  /// Keeps the original text when a legacy or imported row differs from its document.
  static Map<String, Object?> compactJsonForStorage(Map<String, Object?> json) {
    final text = json['plainText'];
    final document = json['document'];
    final derive =
        !kIsWeb &&
        json['lock'] == null &&
        json['purged'] != true &&
        hasLongPlainText(text) &&
        document is Map &&
        _documentText(document.cast<String, Object?>()) == text;
    if (!derive && !json.containsKey(_derivedTextKey)) return json;
    return {
      for (final entry in json.entries)
        if (entry.key != _derivedTextKey)
          if (derive && entry.key == 'plainText') _derivedTextKey: true else entry.key: entry.value,
    };
  }

  static bool hasLongPlainText(Object? text) => text is String && text.length > _storedTextLimit;

  /// Expands only the local marker and preserves other fields from the stored sync row.
  static Map<String, Object?> expandStoredJson(Map<String, Object?> json) {
    if (!_hasDerivedText(json)) return json;
    return {
      for (final entry in json.entries)
        if (entry.key == _derivedTextKey)
          'plainText': _documentText((json['document'] as Map).cast<String, Object?>())
        else
          entry.key: entry.value,
    };
  }

  static bool _hasDerivedText(Map<String, Object?> json) =>
      json[_derivedTextKey] == true &&
      !json.containsKey('plainText') &&
      json['lock'] == null &&
      json['purged'] != true;

  factory Note.fromJson(Map<String, Object?> json) => Note._decode(json, derivedText: false);

  factory Note.fromStoredJson(Map<String, Object?> json) =>
      Note._decode(json, derivedText: _hasDerivedText(json));

  factory Note._decode(Map<String, Object?> json, {required bool derivedText}) => Note(
    id: json['id'] as String,
    folderId: json['folderId'] as String,
    trashRootId: json['trashRootId'] as String?,
    document: Map<String, Object?>.from(json['document'] as Map),
    title: json['title'] as String? ?? '',
    preview: json['preview'] as String? ?? '',
    plainText: derivedText ? null : json['plainText'] as String? ?? '',
    tags: List<String>.from(json['tags'] as List? ?? const []),
    createdAt: json['createdAt'] as int,
    updatedAt: json['updatedAt'] as int,
    editedAt: json['editedAt'] as int? ?? json['updatedAt'] as int,
    pinned: json['pinned'] as bool? ?? false,
    deletedAt: json['deletedAt'] as int?,
    purged: json['purged'] as bool? ?? false,
    lock: (json['lock'] as Map?)?.cast<String, Object?>(),
    readOnly: json['readOnly'] as bool? ?? false,
    textSize: NoteTextSize.values.asNameMap()[json['textSize']] ?? NoteTextSize.standard,
    font: NoteFont.values.asNameMap()[json['font']] ?? NoteFont.inter,
    attachmentView:
        AttachmentView.values.asNameMap()[json['attachmentView']] ?? AttachmentView.large,
    mathResults: MathResults.values.asNameMap()[json['mathResults']] ?? MathResults.suggest,
    pageBackground:
        PageBackground.values.asNameMap()[json['pageBackground']] ?? PageBackground.none,
  );
}

/// The text size choices of Note Options.
enum NoteTextSize {
  small('Small', 0.9),
  standard('Default', 1),
  large('Large', 1.15);

  const NoteTextSize(this.label, this.scale);

  final String label;
  final double scale;
}

enum NoteFont {
  inter('Inter', 'Inter'),
  serif('Serif', 'serif'),
  monospace('Monospace', 'monospace');

  const NoteFont(this.label, this.family);

  final String label;
  final String family;
}

enum AttachmentView {
  small('Small'),
  large('Large');

  const AttachmentView(this.label);

  final String label;
}

enum PageBackground {
  none('None'),
  cream('Cream'),
  rose('Rose'),
  sage('Sage'),
  blue('Blue');

  const PageBackground(this.label);

  final String label;
}

enum MathResults {
  insert('Insert Results'),
  suggest('Suggest Result'),
  off('Off');

  const MathResults(this.label);

  final String label;
}

/// How a note list is sorted. Matches the Notes setting "Sort Notes By".
enum NoteSort { dateEdited, dateCreated, title }

/// The direction of a [NoteSort]: [natural] is newest first for dates and A to Z for titles.
enum SortDirection {
  natural,
  reversed;

  String label(NoteSort sort) => switch ((sort, this)) {
    (NoteSort.title, natural) => 'A to Z',
    (NoteSort.title, reversed) => 'Z to A',
    (_, natural) => 'Newest First',
    (_, reversed) => 'Oldest First',
  };
}
