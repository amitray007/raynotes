import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../data/blobs/binary_resolver.dart';
import '../../data/note_content.dart';

/// The fonts of a note PDF. Inter is the app's own font; Monostyled and code
/// use the PDF standard Courier.
class PdfFonts {
  const PdfFonts({
    required this.regular,
    required this.bold,
    required this.italic,
    required this.boldItalic,
    required this.mono,
  });

  final pw.Font regular;
  final pw.Font bold;
  final pw.Font italic;
  final pw.Font boldItalic;
  final pw.Font mono;
}

Future<PdfFonts> loadPdfFonts() async {
  Future<pw.Font> inter(String name) async =>
      pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-$name.ttf'));
  return PdfFonts(
    regular: await inter('Regular'),
    bold: await inter('Bold'),
    italic: await inter('Italic'),
    boldItalic: await inter('BoldItalic'),
    mono: pw.Font.courier(),
  );
}

/// A clean A4 PDF of the note document JSON: headings, text, lists,
/// checklists, quotes, tables, Monostyled lines and photos.
Future<Uint8List> noteToPdf(
  Map<String, Object?> document, {
  PdfFonts? fonts,
  BinaryResolver binaries = const BinaryResolver(),
}) async {
  final root = document['document'];
  final images = <String, pw.MemoryImage>{};
  for (final value in notePhotos(root).toSet()) {
    try {
      final bytes = await binaries.loadBinary(value);
      if (bytes != null) images[value] = pw.MemoryImage(bytes);
    } catch (_) {
      // A missing or damaged photo does not prevent exporting the note.
    }
  }
  final writer = _PdfWriter(fonts ?? await loadPdfFonts(), images);
  final blocks = root is Map ? _childrenOf(root) : const <Map>[];
  final pdf = pw.Document()
    ..addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(48),
        build: (_) => writer.blocks(blocks),
      ),
    );
  return pdf.save();
}

const _bodySize = 11.5;
const _headingSizes = {1: 26.0, 2: 19.0, 3: 15.0};
const _ink = PdfColors.grey900;
const _soft = PdfColors.grey600;
const _link = PdfColors.blue700;

List<Map> _childrenOf(Map node) => [
  if (node['children'] is List) ...(node['children'] as List).whereType<Map>(),
];

Map _dataOf(Map node) => node['data'] is Map ? node['data'] as Map : const {};

class _PdfWriter {
  _PdfWriter(this.fonts, this.images);

  final PdfFonts fonts;
  final Map<String, pw.MemoryImage> images;

  pw.TextStyle get _base =>
      pw.TextStyle(font: fonts.regular, fontSize: _bodySize, lineSpacing: 3, color: _ink);

  List<pw.Widget> blocks(List<Map> nodes) {
    final widgets = <pw.Widget>[];
    var number = 0;
    for (final node in nodes) {
      number = node['type'] == 'numbered_list' ? number + 1 : 0;
      widgets.add(_block(node, number));
    }
    return widgets;
  }

  pw.Widget _block(Map node, int number) {
    final children = _childrenOf(node);
    final block = switch (node['type']) {
      'heading' => _heading(node),
      'bulleted_list' => _item(
        pw.Text(_dataOf(node)['dashed'] == true ? '–' : '•', style: _base),
        node,
      ),
      'numbered_list' => _item(pw.Text('$number.', style: _base), node),
      'todo_list' => _item(_checkbox(_dataOf(node)['checked'] == true), node),
      'quote' => _quote(node),
      'divider' => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 8),
        child: pw.Divider(color: PdfColors.grey400, thickness: 0.6),
      ),
      'image' => _photo(node),
      'table' => _table(node),
      _ => _paragraph(node),
    };
    if (children.isEmpty || node['type'] == 'table') return block;
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        block,
        pw.Padding(
          padding: const pw.EdgeInsets.only(left: 18),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: blocks(children),
          ),
        ),
      ],
    );
  }

  pw.Widget _paragraph(Map node) {
    final mono = _dataOf(node)['monostyled'] == true;
    final style = mono ? _base.copyWith(font: fonts.mono, fontSize: 10.5) : _base;
    return _text(node, style, bottom: mono ? 1 : 6);
  }

  pw.Widget _heading(Map node) {
    final level = (_dataOf(node)['level'] as num?)?.toInt() ?? 1;
    final style = _base.copyWith(
      font: fonts.bold,
      fontSize: _headingSizes[level] ?? 12.5,
      lineSpacing: 2,
    );
    return pw.Padding(
      padding: pw.EdgeInsets.only(top: level == 1 ? 0 : 8),
      child: _text(node, style, bottom: 6),
    );
  }

  pw.Widget _quote(Map node) => pw.Container(
    margin: const pw.EdgeInsets.only(bottom: 6),
    padding: const pw.EdgeInsets.only(left: 10),
    decoration: const pw.BoxDecoration(
      border: pw.Border(left: pw.BorderSide(color: PdfColors.grey400, width: 2)),
    ),
    child: _text(node, _base.copyWith(color: _soft)),
  );

  pw.Widget _item(pw.Widget marker, Map node) => pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.SizedBox(width: 22, child: marker),
      pw.Expanded(child: _text(node, _base, bottom: 4)),
    ],
  );

  /// Inter has no checkbox glyphs, so the box is drawn.
  pw.Widget _checkbox(bool checked) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 2),
    child: pw.Container(
      width: 9,
      height: 9,
      padding: const pw.EdgeInsets.all(1.8),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _ink, width: 0.8)),
      child: checked ? pw.Container(color: _ink) : null,
    ),
  );

  pw.Widget _photo(Map node) {
    final image = images[_dataOf(node)['url']];
    if (image == null) return pw.SizedBox();
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 6),
      child: pw.ConstrainedBox(
        constraints: const pw.BoxConstraints(maxHeight: 320),
        child: pw.Image(image, fit: pw.BoxFit.contain),
      ),
    );
  }

  pw.Widget _table(Map node) {
    final rows = <int, Map<int, String>>{};
    for (final cell in _childrenOf(node)) {
      final data = _dataOf(cell);
      final row = (data['rowPosition'] as num?)?.toInt() ?? 0;
      final col = (data['colPosition'] as num?)?.toInt() ?? 0;
      rows.putIfAbsent(row, () => {})[col] = _plainText(cell);
    }
    final width = rows.values.fold(0, (w, r) => r.keys.fold(w, (m, k) => k >= m ? k + 1 : m));
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 6),
      child: pw.Table(
        border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.6),
        children: [
          for (final row in (rows.keys.toList()..sort()))
            pw.TableRow(
              children: [
                for (var col = 0; col < width; col++)
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Text(rows[row]![col] ?? '', style: _base),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// The text of [node] with its inline styles; an empty line keeps its height.
  pw.Widget _text(Map node, pw.TextStyle style, {double bottom = 0}) {
    final spans = _spans(_dataOf(node)['delta'], style);
    return pw.Padding(
      padding: pw.EdgeInsets.only(bottom: bottom),
      child: spans.isEmpty
          ? pw.SizedBox(height: style.fontSize ?? _bodySize)
          : pw.RichText(
              text: pw.TextSpan(style: style, children: spans),
            ),
    );
  }

  List<pw.InlineSpan> _spans(Object? delta, pw.TextStyle base) => [
    if (delta is List)
      for (final op in delta.whereType<Map>())
        if (op['insert'] is String && (op['insert'] as String).isNotEmpty)
          pw.TextSpan(
            text: op['insert'] as String,
            style: _inlineStyle(op['attributes'] is Map ? op['attributes'] as Map : const {}, base),
          ),
  ];

  pw.TextStyle _inlineStyle(Map attributes, pw.TextStyle base) {
    final bold = attributes['bold'] == true || base.font == fonts.bold;
    final italic = attributes['italic'] == true;
    final linked = attributes['href'] != null;
    final underline = attributes['underline'] == true || linked;
    final strike = attributes['strikethrough'] == true;
    return base.copyWith(
      font: attributes['code'] == true
          ? fonts.mono
          : bold
          ? (italic ? fonts.boldItalic : fonts.bold)
          : (italic ? fonts.italic : base.font),
      color: linked ? _link : null,
      decoration: underline || strike
          ? pw.TextDecoration.combine([
              if (underline) pw.TextDecoration.underline,
              if (strike) pw.TextDecoration.lineThrough,
            ])
          : null,
    );
  }

  String _plainText(Map node) {
    final delta = _dataOf(node)['delta'];
    final own = delta is List ? delta.whereType<Map>().map((op) => op['insert']).join() : '';
    return [own, ..._childrenOf(node).map(_plainText)].where((s) => s.isNotEmpty).join('\n');
  }
}
