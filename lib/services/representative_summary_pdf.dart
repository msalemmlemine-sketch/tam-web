import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'representative_analysis.dart';

class RepresentativeSummaryPdf {
  // Only institution totals are passed to this renderer. It cannot access
  // individual names, payment histories or telephone numbers.
  static Future<Uint8List> build({
    required RepresentativeAnalysis analysis,
    required DateTime asOf,
  }) async {
    final regular =
        pw.Font.ttf(await rootBundle.load('assets/fonts/arabic_regular.ttf'));
    final bold =
        pw.Font.ttf(await rootBundle.load('assets/fonts/arabic_bold.ttf'));
    final doc = pw.Document(title: 'TAM aggregate institutional subscriptions');
    final isoDate = asOf.toIso8601String().split('T').first;
    pw.Widget cell(Object value) => pw.Text(
          value.toString(),
          style: const pw.TextStyle(fontSize: 9),
          textDirection: value.toString() == 'غير قابل للحساب'
              ? pw.TextDirection.rtl
              : pw.TextDirection.ltr,
          textAlign: pw.TextAlign.center,
        );
    List<Object> row(InstitutionTotals r, {String? label}) => [
          cell(RepresentativeAnalysis.percent(r.coverage)),
          cell(r.remaining),
          cell(r.paid),
          cell(r.due),
          cell(r.owing),
          cell(r.members),
          pw.Text(label ?? r.label,
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: const pw.TextStyle(fontSize: 9)),
        ];
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(32),
      maxPages: 250,
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      header: (_) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 12),
        child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('تحالف أساتذة موريتانيا',
                  style: pw.TextStyle(font: bold, color: PdfColors.teal900)),
              pw.Text('الكشف الإجمالي لاشتراكات المؤسسات',
                  style: pw.TextStyle(font: bold, fontSize: 18)),
              pw.Row(children: [
                pw.Text('الوضعية حتى: '),
                pw.Text(isoDate, textDirection: pw.TextDirection.ltr)
              ]),
            ]),
      ),
      footer: (c) => pw.Text(
          'صفحة ${c.pageNumber} • المبالغ بالأوقية • عرض إجمالي دون أسماء المنتسبين',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      build: (_) => [
        pw.Text(
            'منذ يناير 2026 • النطاق المصرّح به للممثل فقط • ترتيب تنازلي حسب المتبقي'),
        pw.SizedBox(height: 6),
        pw.Text(RepresentativeAnalysis.metricNote),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: const [
            'نسبة التسديد',
            'المتبقي',
            'المدفوع',
            'المستحق',
            'عليهم متبقٍ',
            'عدد المنتسبين',
            'المؤسسة'
          ],
          headerDirection: pw.TextDirection.rtl,
          headerStyle: pw.TextStyle(font: bold, fontSize: 9),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.teal50),
          cellAlignment: pw.Alignment.center,
          cellAlignments: const {6: pw.Alignment.centerRight},
          defaultColumnWidth: const pw.FlexColumnWidth(1),
          columnWidths: const {6: pw.FlexColumnWidth(2.2)},
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.55),
          data: [
            for (final i in analysis.institutions) row(i),
            row(analysis.total, label: 'الإجمالي'),
          ],
        ),
        pw.SizedBox(height: 14),
        pw.Text('قراءة المؤشرات',
            style: pw.TextStyle(font: bold, fontSize: 13)),
        for (final note in analysis.findings)
          pw.Padding(
              padding: const pw.EdgeInsets.only(top: 5), child: pw.Text(note)),
      ],
    ));
    return doc.save();
  }
}
