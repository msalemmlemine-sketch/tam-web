import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'representative_overview.dart';
import 'representative_document_header.dart';

/// Reports mirror the authorized representative view; no additional records or
/// locally cached member tables are queried here.
class RepresentativePdf {
  static Future<Uint8List> build(
    RepresentativeOverview snapshot, {
    RepresentativeMember? member,
  }) async {
    if (member != null && !snapshot.members.contains(member)) {
      throw ArgumentError('Member is not in this snapshot');
    }
    final rows = member == null ? snapshot.members : [member];
    if (rows.isEmpty) throw ArgumentError('Empty snapshot');
    final regular =
        pw.Font.ttf(await rootBundle.load('assets/fonts/arabic_regular.ttf'));
    final bold =
        pw.Font.ttf(await rootBundle.load('assets/fonts/arabic_bold.ttf'));
    final doc = pw.Document(title: 'TAM subscription summary');
    final scope = snapshot.scope == 'district' ? 'المقاطعة' : 'المؤسسة';
    final date = snapshot.asOf.toIso8601String().split('T').first;
    final sumDue = rows.fold(0, (sum, row) => sum + row.due);
    final sumPaid = rows.fold(0, (sum, row) => sum + row.paid);
    final sumRemaining = rows.fold(0, (sum, row) => sum + row.remaining);
    final header =
        await RepresentativeDocumentHeader.load(snapshot.collectionPhone);
    final payments = [
      for (final row in rows)
        for (final item in row.payments) (row, item)
    ]..sort((a, b) {
        final da = DateTime.tryParse(a.$2.date ?? '');
        final db = DateTime.tryParse(b.$2.date ?? '');
        if (da == null || db == null) {
          return da == null ? (db == null ? 0 : 1) : -1;
        }
        return da.compareTo(db);
      });

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.symmetric(horizontal: 30, vertical: 18),
      maxPages: 500,
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      header: (context) => context.pageNumber == 1
          ? header.build(
              title: member == null ? 'كشف اشتراكات جماعي' : 'كشف اشتراك فردي',
              subtitle: '$scope: ${snapshot.name} • الوضعية حتى: $date',
              bold: bold,
              regular: regular,
            )
          : pw.SizedBox(),
      footer: (context) => pw.Text(
        'صفحة ${context.pageNumber} • كشف متابعة وليس وصل دفع',
        style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
      ),
      build: (_) => [
        pw.Text(
          'المبالغ بالأوقية. يعكس الكشف حساب الاشتراك الظاهر للممثل حسب التعرفة الشهرية المتاحة. دفعات ما قبل 2026 غير محتسبة.',
          style: const pw.TextStyle(fontSize: 10),
        ),
        pw.SizedBox(height: 7),
        _table(
          ['المتبقي', 'المدفوع', 'المستحق', 'المؤسسة', 'المنتسب'],
          [
            for (final row in rows)
              [row.remaining, row.paid, row.due, row.institution, row.name],
            [sumRemaining, sumPaid, sumDue, '', 'الإجمالي'],
          ],
        ),
        pw.SizedBox(height: 9),
        pw.Text('تفاصيل الدفعات المحتسبة',
            style: pw.TextStyle(font: bold, fontSize: 13)),
        pw.SizedBox(height: 4),
        if (payments.isEmpty)
          pw.Text('لا توجد دفعات محتسبة.')
        else
          _table(
            ['المبلغ', 'سنة الاستحقاق', 'تاريخ القبض', 'المؤسسة', 'المنتسب'],
            [
              for (final (row, item) in payments)
                [
                  item.amount,
                  item.year,
                  item.date ?? 'غير مسجّل',
                  row.institution,
                  row.name
                ],
            ],
          ),
      ],
    ));
    return doc.save();
  }

  static pw.Widget _table(
    List<String> headers,
    List<List<Object>> data,
  ) =>
      pw.TableHelper.fromTextArray(
        headerDirection: pw.TextDirection.rtl,
        cellBuilder: (index, data, _) => pw.Text(
          data.toString(),
          textDirection: index >= 3 || data == 'غير مسجّل'
              ? pw.TextDirection.rtl
              : pw.TextDirection.ltr,
          textAlign: index >= 3 ? pw.TextAlign.right : pw.TextAlign.center,
          style: const pw.TextStyle(fontSize: 9),
        ),
        headers: headers,
        data: data,
        headerDecoration: const pw.BoxDecoration(color: PdfColors.teal50),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
        cellStyle: const pw.TextStyle(fontSize: 9),
        cellAlignments: {
          for (var i = 0; i < 5; i++)
            i: i >= 3 ? pw.Alignment.centerRight : pw.Alignment.center
        },
        columnWidths: const {
          0: pw.FlexColumnWidth(1),
          1: pw.FlexColumnWidth(1),
          2: pw.FlexColumnWidth(1),
          3: pw.FlexColumnWidth(1.45),
          4: pw.FlexColumnWidth(1.75),
        },
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
      );
}
