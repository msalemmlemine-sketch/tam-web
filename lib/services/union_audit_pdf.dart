import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

Future<Uint8List> buildUnionAuditPdf({
  required String title,
  required String filters,
  required String asOf,
  required List<(String, String)> rows,
}) async {
  final regular =
      pw.Font.ttf(await rootBundle.load('assets/fonts/arabic_regular.ttf'));
  final bold =
      pw.Font.ttf(await rootBundle.load('assets/fonts/arabic_bold.ttf'));
  final document = pw.Document();
  final green = const PdfColor.fromInt(0xff0d5344);
  String bounded(String s, int n) {
    final plain =
        s.replaceAll(RegExp(r'[\u202a-\u202e\u2066-\u2069]'), '').trim();
    final values = plain.runes.take(n + 1).toList();
    return values.length > n
        ? "${String.fromCharCodes(values.take(n))}…"
        : plain;
  }

  document.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    maxPages: rows.length + 2,
    textDirection: pw.TextDirection.rtl,
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
    footer: (ctx) => pw.Text(
      '${ctx.pageNumber} / ${ctx.pagesCount}',
      style: const pw.TextStyle(fontSize: 9),
      textDirection: pw.TextDirection.ltr,
    ),
    build: (ctx) => [
      pw.Text('تحالف أساتذة موريتانيا',
          style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold, color: green, fontSize: 13)),
      pw.Text(title,
          style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold, color: green, fontSize: 21)),
      pw.Text('تقرير رقابي • قراءة فقط • حتى $asOf • ${rows.length} سجل'),
      pw.Text(bounded(filters, 220), style: const pw.TextStyle(fontSize: 10)),
      pw.SizedBox(height: 12),
      for (final (index, row) in rows.indexed)
        pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 5),
          padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: pw.BoxDecoration(
            color: index.isEven
                ? const PdfColor.fromInt(0xffeef5f2)
                : PdfColors.white,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
          ),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(bounded(row.$1, 150),
                    style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold, fontSize: 12)),
                pw.Text(bounded(row.$2, 440),
                    style: const pw.TextStyle(fontSize: 10)),
              ]),
        ),
    ],
  ));
  return document.save();
}
