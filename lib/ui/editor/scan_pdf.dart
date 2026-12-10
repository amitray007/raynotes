import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

Future<Uint8List> scanPdf(Uint8List bytes) {
  final image = pw.MemoryImage(bytes);
  final format = image.width! > image.height! ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
  final pdf = pw.Document()
    ..addPage(
      pw.Page(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(16),
        build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
      ),
    );
  return pdf.save();
}
