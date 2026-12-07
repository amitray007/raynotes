import 'package:appflowy_editor/appflowy_editor.dart';

String noteToMarkdown(Map<String, Object?> document) {
  if (document['document'] == null) return '';
  return documentToMarkdown(Document.fromJson(Map<String, dynamic>.from(document)));
}
