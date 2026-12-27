import 'supabase_service.dart';
import 'receipt_payment_details.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../models/payment_method.dart';
import 'cloud_config.dart';
import 'payment_receipt_service.dart';

import 'package:csv/csv.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/database/app_database.dart';
import 'file_delivery.dart';
import 'org_logo.dart';
import 'brakna_document_seal.dart';
import 'institution_rep_service.dart';
import 'payment_analysis.dart';
import 'overdue_grouping.dart';
import 'permission_service.dart';
import '../models/app_role.dart';

class ExportService {
  // ============================================================
  // ثوابت التصميم والألوان الرسمية
  // ============================================================
  static const PdfColor primaryColor = PdfColor.fromInt(0xFF0D5344);
  static const PdfColor tableHeaderColor = PdfColor.fromInt(0xFFE2EFEA);
  static const PdfColor alternateRowColor = PdfColor.fromInt(0xFFF9FBFA);
  static const PdfColor borderColor = PdfColor.fromInt(0xFFD1DCD6);

  // ============================================================
  // الملفات المؤقتة
  // ============================================================

  // ============================================================
  // تحميل الخطوط
  // ============================================================

  Future<pw.Font?> _tryLoadFont(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      return pw.Font.ttf(data);
    } catch (_) {
      return null;
    }
  }

  // ============================================================
  // قراءة الإعدادات
  // ============================================================

  Future<String?> _getSetting(String key) async {
    try {
      final db = await AppDatabase.instance.database;
      final rows = await db.query(
        'settings',
        columns: ['setting_value'],
        where: 'setting_key = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final val = rows.first['setting_value']?.toString().trim();
      return (val == null || val.isEmpty) ? null : val;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _getFirstSetting(List<String> keys) async {
    for (final key in keys) {
      final val = await _getSetting(key);
      if (val != null && val.isNotEmpty) return val;
    }
    return null;
  }

  Future<_OrganizationInfo> _loadOrganizationInfo() async {
    String orgName = await _getSetting('org_name') ?? 'تحالف أساتذة موريتانيا';
    orgName = orgName.replaceAll('(تام)', '').replaceAll('تام', '').trim();

    String shortName = await _getSetting('org_short') ?? 'APM';
    if (shortName == 'تام') shortName = 'APM';

    String? orgSec = await _getFirstSetting([
      'organization_secretary_name',
      'org_secretary_name',
      'secretary_name',
    ]);
    String? regCap = await _getFirstSetting([
      'regional_captain_name',
      'captain_name',
      'regional_captain',
    ]);
    String? finSec = await _getFirstSetting([
      'finance_secretary_name',
      'org_finance_secretary_name',
      'finance_name',
    ]);

    try {
      final db = await AppDatabase.instance.database;
      if (orgSec == null) {
        final r = await db.query(
          'users',
          columns: ['display_name'],
          where: 'role = ?',
          whereArgs: ['organization_secretary'],
          limit: 1,
        );
        if (r.isNotEmpty) orgSec = r.first['display_name']?.toString().trim();
      }
      if (regCap == null) {
        final r = await db.query(
          'users',
          columns: ['display_name'],
          where: 'role = ?',
          whereArgs: ['regional_captain'],
          limit: 1,
        );
        if (r.isNotEmpty) regCap = r.first['display_name']?.toString().trim();
      }
      if (finSec == null) {
        final r = await db.query(
          'users',
          columns: ['display_name'],
          where: 'role = ?',
          whereArgs: ['finance_secretary'],
          limit: 1,
        );
        if (r.isNotEmpty) finSec = r.first['display_name']?.toString().trim();
      }
    } catch (_) {}

    return _OrganizationInfo(
      name: orgName,
      shortName: shortName,
      organizationSecretary: orgSec,
      financeSecretary: finSec,
      regionalCaptain: regCap,
    );
  }

  Future<pw.ImageProvider?> _loadLogo() async {
    try {
      final b = await OrgLogo.load();
      if (b != null && b.isNotEmpty) return pw.MemoryImage(b);
    } catch (_) {}
    try {
      final data = await rootBundle.load('assets/icon.png');
      final b = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      if (b.isNotEmpty) return pw.MemoryImage(b);
    } catch (_) {}
    return null;
  }

  String _formatDateTime(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  String _cleanCellText(dynamic text) {
    if (text == null) return '-';
    final str = text.toString().trim();
    if (str.isEmpty || str.toLowerCase() == 'مفقود' || str.toLowerCase() == 'null') {
      return '-';
    }
    return str;
  }

  // ============================================================
  // ترويسة التقارير الرسمية
  // ============================================================

  pw.Widget _buildOfficialHeader({
    required _OrganizationInfo organization,
    required pw.ImageProvider? logo,
    required String title,
    required String generatedAt,
    required pw.Font? regular,
    required pw.Font? bold,
  }) {
    final fullOrgTitle = organization.shortName.isNotEmpty
        ? '${organization.name} (${organization.shortName})'
        : organization.name;

    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 12),
      child: pw.Column(
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  if (logo != null)
                    pw.Container(
                      width: 42,
                      height: 42,
                      margin: const pw.EdgeInsets.only(left: 8),
                      child: pw.Image(logo),
                    ),
                  pw.Text(
                    fullOrgTitle,
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(
                      font: bold ?? regular,
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: primaryColor,
                    ),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'تاريخ الإصدار',
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(
                      font: regular,
                      fontSize: 7.5,
                      color: PdfColors.grey600,
                    ),
                  ),
                  pw.Text(
                    generatedAt,
                    textDirection: pw.TextDirection.ltr,
                    style: pw.TextStyle(
                      font: regular,
                      fontSize: 8,
                      color: PdfColors.grey800,
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 10),
            decoration: const pw.BoxDecoration(
              color: primaryColor,
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Text(
              title,
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                font: bold ?? regular,
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _buildFooter({
    required pw.Context context,
    required _OrganizationInfo organization,
    required pw.Font? regular,
  }) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 8),
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: borderColor, width: 0.5)),
      ),
      child: pw.Column(
        children: [
          pw.Text(
            'منصة تحالف أساتذة موريتانيا (APM) - تقرير رسمي معتمد',
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: regular,
              fontSize: 7,
              color: PdfColors.grey600,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                organization.shortName,
                textDirection: pw.TextDirection.rtl,
                style: pw.TextStyle(
                  font: regular,
                  fontSize: 7.5,
                  color: PdfColors.grey600,
                ),
              ),
              pw.Text(
                'صفحة ${context.pageNumber} من ${context.pagesCount}',
                textDirection: pw.TextDirection.rtl,
                style: pw.TextStyle(
                  font: regular,
                  fontSize: 7.5,
                  color: PdfColors.grey700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  pw.Widget _buildSignatures({
    required _OrganizationInfo organization,
    required pw.Font? regular,
    required pw.Font? bold,
  }) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 16),
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
        children: [
          _buildSigItem('النقيب الجهوي', organization.regionalCaptain ?? '', regular, bold),
          _buildSigItem('أمين التنظيم', organization.organizationSecretary ?? '', regular, bold),
          _buildSigItem('أمين المالية', organization.financeSecretary ?? '', regular, bold),
        ],
      ),
    );
  }

  pw.Widget _buildSigItem(String role, String name, pw.Font? regular, pw.Font? bold) {
    return pw.Column(
      children: [
        pw.Text(
          role,
          textDirection: pw.TextDirection.rtl,
          style: pw.TextStyle(
            font: bold ?? regular,
            fontSize: 8.5,
            fontWeight: pw.FontWeight.bold,
            color: primaryColor,
          ),
        ),
        pw.SizedBox(height: 22),
        pw.Text(
          name,
          textDirection: pw.TextDirection.rtl,
          style: pw.TextStyle(
            font: bold ?? regular,
            fontSize: 8.5,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Container(width: 80, height: 0.5, color: PdfColors.grey500),
      ],
    );
  }

  // ============================================================
  // 1. تقرير متعدد الأقسام مع لوحة المؤشرات والتحليل
  // ============================================================

  Future<void> exportPdfReport({
    required String fileName,
    required String title,
    List<ReportSummaryCard> cards = const [],
    ReportStrategicSection? strategicSection,
    required List<ReportTableSection> sections,
  }) async {
    final doc = pw.Document();
    final regular = await _tryLoadFont('assets/fonts/arabic_regular.ttf');
    final bold = await _tryLoadFont('assets/fonts/arabic_bold.ttf');
    final organization = await _loadOrganizationInfo();
    final logo = await _loadLogo();
    final generatedAt = _formatDateTime(DateTime.now());

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape, // عرضي لراحة الأعمدة العشرة
        margin: const pw.EdgeInsets.all(20),
        textDirection: pw.TextDirection.rtl,
        theme: regular != null
            ? pw.ThemeData.withFont(base: regular, bold: bold ?? regular)
            : null,
        header: (context) => context.pageNumber == 1
            ? _buildOfficialHeader(
                organization: organization,
                logo: logo,
                title: title,
                generatedAt: generatedAt,
                regular: regular,
                bold: bold,
              )
            : pw.SizedBox(),
        footer: (context) => _buildFooter(
          context: context,
          organization: organization,
          regular: regular,
        ),
        build: (context) {
          final widgets = <pw.Widget>[];

          // بطاقات المؤشرات
          if (cards.isNotEmpty) {
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 8),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: cards.map((c) => pw.Expanded(
                    child: pw.Container(
                      margin: const pw.EdgeInsets.symmetric(horizontal: 2.5),
                      padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                      decoration: pw.BoxDecoration(
                        color: const PdfColor.fromInt(0xFFF7FAF9),
                        border: pw.Border.all(color: borderColor, width: 0.6),
                        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
                      ),
                      child: pw.Column(
                        children: [
                          pw.Text(
                            c.value,
                            style: pw.TextStyle(
                              font: bold ?? regular,
                              fontSize: 11,
                              fontWeight: pw.FontWeight.bold,
                              color: c.accentColor ?? primaryColor,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            c.title,
                            textDirection: pw.TextDirection.rtl,
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(font: regular, fontSize: 6.8),
                          ),
                        ],
                      ),
                    ),
                  )).toList(),
                ),
              ),
            );
          }

          // التحليل الاستراتيجي والتوصيات
          if (strategicSection != null) {
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 8),
                padding: const pw.EdgeInsets.all(7),
                decoration: pw.BoxDecoration(
                  color: const PdfColor.fromInt(0xFFF2F7F4),
                  borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
                  border: pw.Border.all(color: primaryColor, width: 0.7),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'الرؤية الاستراتيجية وخطة العمل الميدانية: ${strategicSection.title}',
                      textDirection: pw.TextDirection.rtl,
                      style: pw.TextStyle(
                        font: bold ?? regular,
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      strategicSection.diagnosis,
                      textDirection: pw.TextDirection.rtl,
                      style: pw.TextStyle(font: regular, fontSize: 7.5, lineSpacing: 1.2),
                    ),
                    if (strategicSection.recommendations.isNotEmpty) ...[
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'التوجيهات الميدانية:',
                        textDirection: pw.TextDirection.rtl,
                        style: pw.TextStyle(
                          font: bold ?? regular,
                          fontSize: 7.8,
                          fontWeight: pw.FontWeight.bold,
                          color: primaryColor,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      ...strategicSection.recommendations.map(
                        (r) => pw.Row(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text('• ', textDirection: pw.TextDirection.rtl, style: pw.TextStyle(font: bold ?? regular, fontSize: 7, color: primaryColor)),
                            pw.Expanded(child: pw.Text(r, textDirection: pw.TextDirection.rtl, style: pw.TextStyle(font: regular, fontSize: 7.2))),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }

          // الجداول بدون أي تغيير في ترتيب الأعمدة الأصلي
          for (final sec in sections) {
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 3, top: 4),
                child: pw.Text(
                  sec.title,
                  textDirection: pw.TextDirection.rtl,
                  style: pw.TextStyle(
                    font: bold ?? regular,
                    fontSize: 8.5,
                    fontWeight: pw.FontWeight.bold,
                    color: primaryColor,
                  ),
                ),
              ),
            );

            widgets.add(
              pw.TableHelper.fromTextArray(
                border: pw.TableBorder.all(color: borderColor, width: 0.5),
                headers: sec.headers,
                data: sec.rows,
                headerStyle: pw.TextStyle(
                  font: bold ?? regular,
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                  color: primaryColor,
                ),
                headerDecoration: const pw.BoxDecoration(color: tableHeaderColor),
                headerAlignment: pw.Alignment.center,
                headerHeight: 20,
                cellHeight: 18,
                cellStyle: pw.TextStyle(font: regular, fontSize: 7),
                cellAlignment: pw.Alignment.center,
                oddRowDecoration: const pw.BoxDecoration(color: alternateRowColor),
              ),
            );
          }

          widgets.add(_buildSignatures(organization: organization, regular: regular, bold: bold));
          return widgets;
        },
      ),
    );

    final bytes = await doc.save();
    await deliverFile(fileName, bytes, text: title);
  }

  // ============================================================
  // 2. تقرير لائحة مجمّعة حسب المؤسسة (لحل خطأ MembersReportScreen)
  // ============================================================

  Future<void> exportPdfGroupedList({
    required String fileName,
    required String title,
    required List<ReportGroupedListSection> groups,
  }) async {
    final doc = pw.Document();
    final regular = await _tryLoadFont('assets/fonts/arabic_regular.ttf');
    final bold = await _tryLoadFont('assets/fonts/arabic_bold.ttf');
    final organization = await _loadOrganizationInfo();
    final logo = await _loadLogo();
    final generatedAt = _formatDateTime(DateTime.now());

    final columnWidths = <int, pw.TableColumnWidth>{
      0: const pw.FlexColumnWidth(1.4),
      1: const pw.FixedColumnWidth(74),
      2: const pw.FixedColumnWidth(58),
      3: const pw.FixedColumnWidth(68),
      4: const pw.FlexColumnWidth(5.0),
      5: const pw.FixedColumnWidth(26),
    };

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(25),
        textDirection: pw.TextDirection.rtl,
        theme: regular != null
            ? pw.ThemeData.withFont(base: regular, bold: bold ?? regular)
            : null,
        header: (context) => context.pageNumber == 1
            ? _buildOfficialHeader(
                organization: organization,
                logo: logo,
                title: title,
                generatedAt: generatedAt,
                regular: regular,
                bold: bold,
              )
            : pw.SizedBox(),
        footer: (context) => _buildFooter(context: context, organization: organization, regular: regular),
        build: (context) {
          final widgets = <pw.Widget>[];
          final headers = ['ملاحظات', 'الهاتف', 'رقم البطاقة', 'الدليل المالي', 'الاسم', '#'];

          for (final group in groups) {
            final tableRows = <List<String>>[];
            for (var i = 0; i < group.rows.length; i++) {
              final r = group.rows[i];
              tableRows.add([
                _cleanCellText(r['notes']),
                _cleanCellText(r['phone']),
                _cleanCellText(r['cardNo']),
                _cleanCellText(r['guide']),
                _cleanCellText(r['name']),
                '${i + 1}',
              ]);
            }

            final groupBar = pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 10),
              decoration: const pw.BoxDecoration(
                color: primaryColor,
                borderRadius: pw.BorderRadius.only(
                  topLeft: pw.Radius.circular(4),
                  topRight: pw.Radius.circular(4),
                ),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    group.groupTitle,
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(
                      font: bold ?? regular,
                      fontSize: 9.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.white,
                    ),
                  ),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: pw.BoxDecoration(
                      color: PdfColors.white,
                      borderRadius: pw.BorderRadius.circular(10),
                    ),
                    child: pw.Text(
                      '${group.rows.length} منتسب',
                      textDirection: pw.TextDirection.rtl,
                      style: pw.TextStyle(
                        font: bold ?? regular,
                        fontSize: 7.5,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                  ),
                ],
              ),
            );

            final table = pw.TableHelper.fromTextArray(
              border: pw.TableBorder.all(color: borderColor, width: 0.5),
              columnWidths: columnWidths,
              headers: headers,
              data: tableRows,
              headerStyle: pw.TextStyle(
                font: bold ?? regular,
                fontSize: 8.5,
                fontWeight: pw.FontWeight.bold,
                color: primaryColor,
              ),
              headerDecoration: const pw.BoxDecoration(color: tableHeaderColor),
              headerAlignment: pw.Alignment.center,
              headerHeight: 22,
              cellHeight: 20,
              cellStyle: pw.TextStyle(font: regular, fontSize: 8, color: PdfColors.black),
              cellAlignment: pw.Alignment.center,
              cellAlignments: {
                0: pw.Alignment.center,
                1: pw.Alignment.center,
                2: pw.Alignment.center,
                3: pw.Alignment.center,
                4: pw.Alignment.centerRight,
                5: pw.Alignment.center,
              },
              rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
              oddRowDecoration: const pw.BoxDecoration(color: alternateRowColor),
            );

            widgets.add(
              pw.Inseparable(
                child: pw.Container(
                  margin: const pw.EdgeInsets.only(top: 8, bottom: 6),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [groupBar, table],
                  ),
                ),
              ),
            );
          }

          widgets.add(_buildSignatures(organization: organization, regular: regular, bold: bold));
          return widgets;
        },
      ),
    );

    final bytes = await doc.save();
    await deliverFile(fileName, bytes, text: title);
  }

  // ============================================================
  // 3. تقرير جدول منفرد (لحل خطأ OverdueReportScreen)
  // ============================================================

  Future<Uint8List> paymentReceiptPdf(PaymentReceipt receipt) async {
    final payment = receipt.payment;
    final regular = await _tryLoadFont('assets/fonts/arabic_regular.ttf');
    if (regular == null) throw StateError('لم يُحمّل الخط العربي.');
    final bold = await _tryLoadFont('assets/fonts/arabic_bold.ttf') ?? regular;
    final orgName = await _getSetting('org_name') ?? 'تحالف أساتذة موريتانيا';
    final logo = await _loadLogo();
    final doc = pw.Document();
    final paymentDetails = await ReceiptPaymentDetails.load(collectionPhone: receipt.collectionPhone);
    final organizationSecretary = await _getSetting('organization_secretary_name');
    final financeSecretary = await _getSetting('finance_secretary_name');
    final regionalCoordinator = await _getSetting('regional_captain_name');
    pw.Widget line(String label, String value, {bool ltr = false}) => pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 8),
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: borderColor, width: .45)),
          ),
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(flex: 2, child: pw.Text(label, style: pw.TextStyle(font: bold, fontSize: 10))),
            pw.Expanded(flex: 3, child: pw.Text(value,
              textDirection: ltr ? pw.TextDirection.ltr : pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right, style: pw.TextStyle(font: regular, fontSize: 10))),
          ]),
        );
    final date = payment.paymentDate;
    final paymentDate = date != null && date.trim().isNotEmpty ? date : 'غير مسجل';
    final methodRef = payment.paymentReference?.trim() ?? '';
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.symmetric(horizontal: 36, vertical: 18),
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      build: (_) => [
        paymentDetails.documentHeader(
          organization: orgName,
          title: receipt.provisional ? 'معاينة غير معتمدة' : 'وصل دفع',
          subtitle: !CloudConfig.enabled ? 'نسخة محلية · لا تتصل بقاعدة الإنتاج' : null,
          logo: logo, bold: bold, regular: regular,
        ),
        line('رقم الوصل', receipt.receiptNumber, ltr: true),
        if (!receipt.provisional)
          line('تاريخ إصدار الوصل', receipt.dateLabel, ltr: true),
        line('المنتسب', receipt.memberName),
        line('تاريخ الدفعة', paymentDate, ltr: date != null && date.trim().isNotEmpty),
        line('سنة الاستحقاق', payment.paymentYear.toString(), ltr: true),
        line('طريقة الدفع', PaymentMethod.labelOf(payment.paymentMethod)),
        if (methodRef.isNotEmpty) line('مرجع العملية', methodRef),
        line('قيمة الاشتراك', PaymentReceipt.amount(payment.subscriptionAmount)),
        if (payment.cardFee != 0) line('رسم البطاقة', PaymentReceipt.amount(payment.cardFee)),
        line('إجمالي هذه الدفعة', PaymentReceipt.amount(payment.totalAmount)),
        pw.SizedBox(height: 8),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(10),
          decoration: const pw.BoxDecoration(color: tableHeaderColor),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(receipt.debtMessage, style: pw.TextStyle(font: bold, fontSize: 12, color: primaryColor)),
            pw.SizedBox(height: 3),
            pw.Text(receipt.provisional ? 'رصيد تقديري غير معتمد.' : 'الرصيد المثبت عند إصدار الوصل، لا يوم الدفع.',
              style: pw.TextStyle(font: regular, fontSize: 8.5)),
          ]),
        ),
        if (!receipt.provisional) ...[
          pw.SizedBox(height: 12),
          ReceiptPaymentDetails.officeholders(bold, regular,
            organizationSecretary: organizationSecretary,
            financeSecretary: financeSecretary,
            regionalCoordinator: regionalCoordinator,
          ),
        ],
      ],
    ));
    return doc.save();
  }

  Future<void> exportPdfTable({
    required String fileName,
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
    List<String>? totalsRow,
    int rightmostColumn = 0,
    bool includeCollectionHeader = false,
  }) async {
    final bytes = await buildPdfTable(
      title: title, headers: headers, rows: rows, totalsRow: totalsRow,
      rightmostColumn: rightmostColumn,
      includeCollectionHeader: includeCollectionHeader,
    );
    await deliverFile(fileName, bytes, text: title);
  }

  List<ReportTableSection> overdueSections(GroupedOverdueReport report) {
    final output = <ReportTableSection>[
      ReportTableSection(
        title: 'ملخص المتأخرات حسب المقاطعات',
        note: 'الأرصدة حتى ${report.date}؛ المبالغ بالأوقية الجديدة (MRU). يشمل الكشف المنتسبين ذوي الرصيد المتبقي فقط، بحسب الدفتر المتاح وقت إعداد التقرير.',
        headers: const ['المقاطعة','المؤسسات','المتأخرون','المستحق','المسوى','المتبقي'],
        rows: [
          for(final d in report.districts)
            [d.name,'${d.institutions.length}','${d.totals.count}',
              d.totals.due.toStringAsFixed(0),d.totals.settled.toStringAsFixed(0),d.totals.remaining.toStringAsFixed(0)],
        ],
        totalsRow: ['الإجمالي العام','${report.institutions.length}','${report.totals.count}',
          report.totals.due.toStringAsFixed(0),report.totals.settled.toStringAsFixed(0),report.totals.remaining.toStringAsFixed(0)],
      ),
    ];
    for(final district in report.districts) {
      for(final institution in district.institutions) {
        output.add(ReportTableSection(
          title: 'المؤسسة: ${institution.name}',
          note: 'المقاطعة: ${district.name} | المتأخرون: ${institution.totals.count} | المتبقي: ${institution.totals.remaining.toStringAsFixed(0)} MRU',
          headers: ['اسم المنتسب - ${institution.name}', 'المستحق','المسوى','المتبقي','المقبوض','غير المخصص'],
          rows: [
            for(final r in institution.rows) [r.member.name,...GroupedOverdueReport.memberNumbers(r)],
          ],
          totalsRow: ['إجمالي المؤسسة',...institution.totals.numbers],
        ));
      }
      output.add(ReportTableSection(
        title:'إجمالي المقاطعة: ${district.name}',
        note:'${district.totals.count} منتسبًا في ${district.institutions.length} مؤسسة',
        headers: const ['المجموع','المستحق','المسوى','المتبقي','المقبوض','غير المخصص'],
        rows: [],
        totalsRow: ['إجمالي المقاطعة',...district.totals.numbers],
      ));
    }
    output.add(ReportTableSection(
      title:'الإجمالي العام لكشف المتأخرات',
      note:'${report.totals.count} منتسبًا في ${report.institutions.length} مؤسسة و${report.districts.length} مقاطعة',
      headers:const ['المجموع','المستحق','المسوى','المتبقي','المقبوض','غير المخصص'],
      rows:[],
      totalsRow:['الإجمالي العام',...report.totals.numbers],
    ));
    return output;
  }

  Future<Uint8List> buildGroupedOverduePdf(GroupedOverdueReport report, {
    Future<String?> Function()? loadCollectionPhone,
  }) async {
    PermissionService.require(Permission.viewReports);
    PermissionService.require(Permission.exportLists);
    final actor=PermissionService.currentUser;
    final account=SupabaseService.user?.id;
    bool authorized()=>actor!=null && actor.isActive && !actor.mustChangePassword &&
      identical(actor,PermissionService.currentUser) && account==SupabaseService.user?.id &&
      PermissionService.can(Permission.viewReports) && PermissionService.can(Permission.exportLists);
    if (!authorized()) throw StateError('الحساب غير مخوّل.');
    final bytes=await buildPdfTable(
      title:'تقرير المتأخرات حسب المؤسسات حتى ${report.date}',
      headers:const ['الاسم'],rows:const [],
      includeCollectionHeader:true,groupedSections:overdueSections(report),
      loadCollectionPhone:loadCollectionPhone,
    );
    if (!authorized()) throw StateError('تغيّرت صلاحية التصدير.');
    return bytes;
  }

  Future<void> exportGroupedOverduePdf(GroupedOverdueReport report) async {
    final bytes=await buildGroupedOverduePdf(report);
    await deliverFile('تقرير_المتأخرات_${report.date}.pdf',bytes,text:'تقرير المتأخرات حسب المؤسسات');
  }

  Future<Uint8List> buildPdfTable({
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
    List<String>? totalsRow,
    int rightmostColumn = 0,
    bool includeCollectionHeader = false,
    Future<String?> Function()? loadCollectionPhone,
    List<ReportTableSection> groupedSections = const [],
  }) async {
    if (rightmostColumn < 0 || rightmostColumn >= headers.length) {
      throw ArgumentError.value(rightmostColumn, 'rightmostColumn');
    }
    // The pdf package's Table slots are physically left-to-right even
    // inside a right-to-left MultiPage. Reorder whole columns, not text.
    final indices = [
      rightmostColumn,
      for (var i = 0; i < headers.length; i++)
        if (i != rightmostColumn) i,
    ].reversed.toList(growable: false);
    List<String> physical(List<String> cells) => [
      for (final index in indices) index < cells.length ? cells[index] : '',
    ];
    final doc = pw.Document();
    final regular = await _tryLoadFont('assets/fonts/arabic_regular.ttf');
    final bold = await _tryLoadFont('assets/fonts/arabic_bold.ttf');
    final organization = await _loadOrganizationInfo();
    final logo = await _loadLogo();
    final generatedAt = _formatDateTime(DateTime.now());

    ReceiptPaymentDetails? unifiedHeader;
    final orgName = await _getSetting('org_name') ?? 'تحالف أساتذة موريتانيا';
    if (includeCollectionHeader) {
      if (regular == null) throw StateError('لم يُحمّل الخط العربي.');
      String? collectionPhone;
      if (loadCollectionPhone != null) {
        collectionPhone = await loadCollectionPhone();
        if (ReceiptPaymentDetails.approvedNumber(collectionPhone ?? '') == null) {
          throw StateError('رقم التحويل غير متاح.');
        }
      } else if (CloudConfig.enabled) {
        final account = SupabaseService.user?.id;
        final response = await SupabaseService.client.rpc('tam_report_collection_phone')
            .timeout(const Duration(seconds: 5));
        if (account == null || SupabaseService.user?.id != account ||
            response is! String || ReceiptPaymentDetails.approvedNumber(response) == null) {
          throw StateError('تعذّر التحقق من رقم التحويل.');
        }
        collectionPhone = response;
      }
      unifiedHeader = await ReceiptPaymentDetails.load(collectionPhone: collectionPhone);
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: includeCollectionHeader
            ? const pw.EdgeInsets.symmetric(horizontal: 36, vertical: 18)
            : const pw.EdgeInsets.all(25),
        textDirection: pw.TextDirection.rtl,
        theme: regular != null
            ? pw.ThemeData.withFont(base: regular, bold: bold ?? regular)
            : null,
        maxPages: 100,
        header: (context) => includeCollectionHeader && context.pageNumber > 1
            ? pw.SizedBox()
            : (unifiedHeader?.documentHeader(
          organization: orgName,
          title: title,
          subtitle: 'تاريخ إعداد الكشف: $generatedAt',
          logo: logo, bold: (bold ?? regular)!, regular: regular!,
        ) ?? _buildOfficialHeader(
          organization: organization,
          logo: logo,
          title: title,
          generatedAt: generatedAt,
          regular: regular,
          bold: bold,
        )),
        footer: (context) => _buildFooter(context: context, organization: organization, regular: regular),
        build: (context) {
          final widgets = <pw.Widget>[];

          if (groupedSections.isNotEmpty) {
            pw.Widget fitted(String value, {required pw.Alignment align,
                required pw.Font? font, required double size, bool rtl=true}) =>
              value.trim().isEmpty ? pw.SizedBox() : pw.Align(
                alignment: align,
                child: pw.FittedBox(fit: pw.BoxFit.scaleDown, alignment: align,
                  child: pw.Text(value, softWrap: false,
                    textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
                    style: pw.TextStyle(font: font, fontSize: size))),
              );
            for (final section in groupedSections) {
              widgets.add(pw.NewPage(freeSpace: 85));
              widgets.add(pw.Container(
                margin: const pw.EdgeInsets.only(top: 8, bottom: 3),
                padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                width: double.infinity,
                color: tableHeaderColor,
                child: fitted(section.title, align: pw.Alignment.centerRight, font: bold ?? regular, size: 11),
              ));
              if (section.note != null) {
                widgets.add(pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 3),
                  child: pw.Text(section.note!, textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(font: regular, fontSize: 8.5)),
                ));
              }
              if (section.headers.isEmpty) continue;
              if (section.rows.any((r)=>r.length!=section.headers.length) ||
                  (section.totalsRow!=null && section.totalsRow!.length!=section.headers.length)) {
                throw StateError('عدد الأعمدة لا يتطابق مع الكشف.');
              }
              final n=section.headers.length;
              pw.TableRow row(List<String> data, {bool header=false, bool total=false, int index=0}) =>
                pw.TableRow(repeat: header,
                  decoration: pw.BoxDecoration(color: header || total ? tableHeaderColor
                      : index.isOdd ? alternateRowColor : PdfColors.white),
                  children: [
                    for(var k=n-1;k>=0;k--)
                      pw.Container(height: header?23:18,
                        padding: const pw.EdgeInsets.symmetric(horizontal: 3,vertical: 2),
                        child: fitted(data[k],align:k==0?pw.Alignment.centerRight:pw.Alignment.center,
                          font: header||total?bold??regular:regular,size:header?8.4:8.7,
                          rtl: header||k==0||!RegExp(r'^[0-9.,%+ /-]+$').hasMatch(data[k]))),
                  ]);
              widgets.add(pw.Table(
                border: pw.TableBorder.all(color: borderColor,width:.45),
                columnWidths:{for(var k=0;k<n;k++) k:pw.FlexColumnWidth(k==n-1?2.8:1)},
                children:[
                  row(section.headers,header:true),
                  for(var k=0;k<section.rows.length;k++) row(section.rows[k],index:k),
                  if(section.totalsRow!=null) row(section.totalsRow!,total:true),
                ],
              ));
            }
          } else {
            widgets.add(
              pw.TableHelper.fromTextArray(
                border: pw.TableBorder.all(color: borderColor, width: 0.5),
                headers: physical(headers),
                data: [
                  for (final row in rows) physical(row),
                  if (totalsRow != null) physical(totalsRow),
                ],
                headerAlignments: {headers.length - 1: pw.Alignment.centerRight},
                cellAlignments: {headers.length - 1: pw.Alignment.centerRight},
                headerDirection: pw.TextDirection.rtl,
                tableDirection: pw.TextDirection.rtl,
                textStyleBuilder: (column, cell, row) => totalsRow != null && row == rows.length + 1
                    ? pw.TextStyle(font: bold ?? regular, fontSize: 8.5, fontWeight: pw.FontWeight.bold)
                    : null,
                cellDecoration: (column, cell, row) => totalsRow != null && row == rows.length + 1
                    ? const pw.BoxDecoration(color: PdfColor.fromInt(0xFFECEFF1))
                    : const pw.BoxDecoration(),
                headerStyle: pw.TextStyle(
                  font: bold ?? regular,
                  fontSize: 8.5,
                  fontWeight: pw.FontWeight.bold,
                  color: primaryColor,
                ),
                headerDecoration: const pw.BoxDecoration(color: tableHeaderColor),
                headerAlignment: pw.Alignment.center,
                headerHeight: includeCollectionHeader ? 18 : 22,
                cellHeight: includeCollectionHeader ? 16 : 20,
                cellPadding: pw.EdgeInsets.symmetric(horizontal: 4, vertical: includeCollectionHeader ? 2 : 5),
                cellStyle: pw.TextStyle(font: regular, fontSize: 8, color: PdfColors.black),
                cellAlignment: pw.Alignment.center,
                rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
                oddRowDecoration: const pw.BoxDecoration(color: alternateRowColor),
              ),
            );
          }

          widgets.add(_buildSignatures(organization: organization, regular: regular, bold: bold));
          return widgets;
        },
      ),
    );

    return doc.save();
  }

  // ============================================================
  // 4. تصدير CSV
  // ============================================================

  /// Specialised financial report: one snapshot drives every figure and all
  /// prose. Existing jurisdiction/role checks are reused for all three seals.
  Future<List<pw.MemoryImage>> _collectionSeals(
    CollectionAnalysis report,
  ) async {
    if (!report.sealEligible ||
        report.accountId != SupabaseService.user?.id ||
        PermissionService.role != AppRole.administrator)
      return const [];
    final db = await AppDatabase.instance.database;
    final pending = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM sync_outbox WHERE synced_at IS NULL',
    );
    if ((pending.single['n'] as int) != 0) return const [];
    try {
      return await BraknaDocumentSeal.loadRoster(report);
    } catch (_) {
      return const [];
    }
  }

  Future<void> exportCollectionReport(CollectionAnalysis report) async {
    PermissionService.require(Permission.exportLists);
    final bytes = await buildCollectionReport(report);
    final name =
        'تقرير_التحصيل_${CollectionAnalysis.day(report.from)}_${CollectionAnalysis.day(report.through)}.pdf';
    await deliverFile(name, bytes, text: 'التقرير التحليلي للاشتراكات');
  }

  Future<Uint8List> buildCollectionReport(CollectionAnalysis report) async {
    PermissionService.require(Permission.exportLists);
    final actor = PermissionService.currentUser;
    if (actor == null || !actor.isActive || actor.mustChangePassword) throw StateError('الحساب غير مخوّل.');
    return _buildCollectionReport(
      report,
      authorized: () =>
          identical(actor, PermissionService.currentUser) &&
          actor.isActive && !actor.mustChangePassword &&
          (!CloudConfig.enabled || actor.cloudUserId == SupabaseService.user?.id) &&
          PermissionService.can(Permission.exportLists),
    );
  }

  /// The district representative receives a fresh snapshot via the existing
  /// scoped RPC. No permission is added to export general reports or seals.
  Future<Uint8List> buildDistrictCollectionReport(
    DistrictCollectionReport shown,
  ) async {
    if (!InstitutionRepService.canUseSnapshot(shown.accountId))
      throw StateError('الصلاحية غير متاحة.');
    final fresh = await InstitutionRepService().districtCollection(
      shown.analysis.year,
    );
    if (fresh == null ||
        fresh.accountId != shown.accountId ||
        fresh.district != shown.district) {
      throw StateError('تغيّر نطاق المقاطعة.');
    }
    return _buildCollectionReport(
      fresh.analysis,
      districtScope: fresh.district,
      authorized: () => InstitutionRepService.canUseSnapshot(fresh.accountId),
    );
  }

  Future<Uint8List> _buildCollectionReport(
    CollectionAnalysis report, {
    String? districtScope,
    required bool Function() authorized,
  }) async {
    if (!authorized()) throw StateError('الصلاحية غير متاحة.');
    final doc = pw.Document();
    final regular = await _tryLoadFont('assets/fonts/arabic_regular.ttf');
    final bold = await _tryLoadFont('assets/fonts/arabic_bold.ttf') ?? regular;
    if (regular == null || bold == null)
      throw StateError('الخط العربي غير متاح.');
    final org = districtScope == null
        ? await _loadOrganizationInfo()
        : const _OrganizationInfo(
            name: "تحالف أساتذة موريتانيا",
            shortName: "APM",
          );
    final logo = await _loadLogo();
    final names = [org.regionalCaptain, org.organizationSecretary, org.financeSecretary];
    final seals = districtScope == null && names.every((n) => n != null && n.trim().isNotEmpty)
        ? await _collectionSeals(report)
        : <pw.MemoryImage>[];
    final stamped = seals.length == 3;
    if (!authorized()) throw StateError('تغيّرت صلاحية التصدير.');
    final state = districtScope != null
        ? 'تقرير المقاطعة - للاطلاع الإداري المحلي، غير مختوم'
        : stamped
        ? 'نسخة مختومة بالأختام الإدارية الثلاثة'
        : 'مسودة للمراجعة — غير مختومة';
    final t = report.total;
    final showPriorDebt = t.priorDebt != 0;
    final headerTitle = districtScope == null
        ? 'التقرير المالي التحليلي | اشتراكات ${report.year}'
        : 'تقرير اشتراكات مقاطعة $districtScope | ${report.year}';
    // Absolute sides inside a fixed-height header keep the issue date on
    // the physical left and the identity on the right on every PDF page.
    pw.Widget reportHeader() => pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 7),
      child: pw.Column(
        children: [
          pw.SizedBox(
            height: 40,
            child: pw.Stack(
              children: [
                pw.Positioned(
                  left: 0,
                  top: 4,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'تاريخ الإصدار (UTC)',
                        textDirection: pw.TextDirection.rtl,
                        style: pw.TextStyle(
                          font: regular,
                          fontSize: 8,
                          color: PdfColors.grey700,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        _formatDateTime(report.capturedAt.toUtc()),
                        textDirection: pw.TextDirection.ltr,
                        style: pw.TextStyle(
                          font: regular,
                          fontSize: 9,
                          color: PdfColors.grey800,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.Positioned(
                  right: 0,
                  top: 0,
                  child: pw.Row(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      if (logo != null)
                        pw.SizedBox(
                          width: 37,
                          height: 37,
                          child: pw.Image(logo),
                        ),
                      pw.SizedBox(width: 7),
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          pw.Text(
                            '${org.name.startsWith("نقابة") ? org.name : "نقابة ${org.name}"} (${org.shortName})',
                            textDirection: pw.TextDirection.rtl,
                            style: pw.TextStyle(
                              font: bold,
                              fontSize: 11,
                              color: primaryColor,
                            ),
                          ),
                          if (stamped)
                            pw.Text(
                              'المكتب الجهوي - ولاية لبراكنة',
                              textDirection: pw.TextDirection.rtl,
                              style: pw.TextStyle(
                                font: regular,
                                fontSize: 8.5,
                                color: PdfColors.grey700,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 10),
            decoration: const pw.BoxDecoration(
              color: primaryColor,
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Text(
              headerTitle,
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                font: bold,
                fontSize: 11.5,
                color: PdfColors.white,
              ),
            ),
          ),
        ],
      ),
    );
    // Separate the numeric section index from the RTL title; never let
    // bidirectional shaping move a number into the title or split a heading.
    pw.Widget heading(String title) {
      final match = RegExp(r'^([0-9]+\.)\s+(.*)$').firstMatch(title);
      final number = match?.group(1);
      final label = match?.group(2) ?? title;
      final style = pw.TextStyle(font: bold, fontSize: 11, color: primaryColor);
      return pw.Container(
        margin: const pw.EdgeInsets.only(top: 8, bottom: 4),
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        width: double.infinity,
        decoration: const pw.BoxDecoration(color: tableHeaderColor),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              alignment: pw.Alignment.centerRight,
              child: pw.Text(label, textDirection: pw.TextDirection.rtl, softWrap: false, style: style),
            ),
          )),
          if (number != null) ...[
            pw.SizedBox(width: 7),
            pw.Text(number, textDirection: pw.TextDirection.ltr, style: style),
          ],
        ]),
      );
    }

    pw.Widget paragraph(String text, {double size = 9.7}) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3),
      child: pw.Text(
        text,
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(font: regular, fontSize: size, lineSpacing: 1.4),
      ),
    );
    pw.Widget summaryCard(String label, String value) => pw.Expanded(
      child: pw.Container(
        margin: const pw.EdgeInsets.symmetric(horizontal: 3),
        height: 59,
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          color: alternateRowColor,
          border: pw.Border.all(color: borderColor, width: 0.7),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        ),
        child: pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.center,
          children: [
            pw.Text(
              value,
              textDirection: pw.TextDirection.ltr,
              style: pw.TextStyle(
                font: bold,
                fontSize: 17,
                color: primaryColor,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              label,
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(font: regular, fontSize: 9),
            ),
          ],
        ),
      ),
    );
    // Render the exact source name in an independent, non-wrapping RTL
    // cell. Fit instead of wrapping so abbreviated prefixes do not fall
    // onto a different line or join punctuation from an adjacent field.
    pw.Widget fixedText(String value, {
      required pw.TextStyle style,
      required pw.Alignment align,
      required bool forceRtl,
    }) => value.trim().isEmpty ? pw.SizedBox() :
      (!forceRtl && RegExp(r'^[0-9.,%+ /-]+$').hasMatch(value) && value.length <= 3)
        ? pw.Align(alignment: align, child: pw.Text(value,
            textDirection: pw.TextDirection.ltr, softWrap: false, style: style))
        : pw.Align(
      alignment: align,
      child: pw.FittedBox(
        fit: pw.BoxFit.scaleDown,
        alignment: align,
        child: pw.Text(
          value, softWrap: false,
          textDirection: forceRtl || !RegExp(r'^[0-9.,%+ /-]+$').hasMatch(value)
              ? pw.TextDirection.rtl : pw.TextDirection.ltr,
          style: style,
        ),
      ),
    );

    pw.Widget table(List<String> headers, List<List<String>> data, {
      Map<int, double> weights = const {},
      Set<int> names = const {0},
      double rowHeight = 17.5,
    }) {
      if (data.any((row) => row.length != headers.length)) {
        throw StateError('عدد أعمدة التقرير غير مطابق.');
      }
      // PDF table coordinates are physical left to right; input remains RTL.
      pw.TableRow row(List<String> values, {required bool header, int index = 0}) => pw.TableRow(
        repeat: header,
        decoration: pw.BoxDecoration(color: header ? tableHeaderColor :
            index.isOdd ? alternateRowColor : PdfColors.white),
        verticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          for (var j = headers.length - 1; j >= 0; j--)
            pw.Container(
              height: header ? 23 : rowHeight,
              padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2),
              child: fixedText(
                values[j],
                style: pw.TextStyle(font: header ? bold : regular, fontSize: header ? 8.8 : 8.8,
                    color: header ? primaryColor : PdfColors.grey900),
                align: names.contains(j) ? pw.Alignment.centerRight : pw.Alignment.center,
                forceRtl: header || names.contains(j),
              ),
            ),
        ],
      );
      return pw.Table(
        border: pw.TableBorder.all(color: borderColor, width: .45),
        columnWidths: {
          for (var i = 0; i < headers.length; i++)
            i: pw.FlexColumnWidth(weights[headers.length - 1 - i] ??
                (names.contains(headers.length - 1 - i) ? 2.5 : 1)),
        },
        children: [
          row(headers, header: true),
          for (var i = 0; i < data.length; i++) row(data[i], header: false, index: i),
        ],
      );
    }

    final metricHeaders = [
      'ذوو الاستحقاق',
      'المستحق',
      'المسوى',
      if (showPriorDebt) 'متبقي السنة' else 'الرصيد المتبقي',
      if (showPriorDebt) 'ديون منذ 2026',
      'نسبة التسوية',
      'اشتراكات الفترة',
      'عدد العمليات',
    ];
    List<String> metrics(CollectionGroup g) => [
      '${g.eligible}', '${g.due}', '${g.settled}', '${g.remaining}',
      if (showPriorDebt) '${g.cumulativeDebt}',
      CollectionAnalysis.rate(g.collectionRate),
      '${g.subscription}', '${g.receipts}',
    ];
    List<String> districtStat(CollectionGroup g) => [g.name, ...metrics(g)];
    List<String> institutionStat(CollectionGroup g) => [g.name, g.district, ...metrics(g)];
    pw.Widget institutionTable(List<CollectionGroup> groups) => table(
      ['المؤسسة', 'المقاطعة', ...metricHeaders],
      groups.map(institutionStat).toList(),
      weights: const {0:3.1, 1:1.65}, names: const {0,1},
    );
    final chartCashColor = PdfColor.fromInt(0xFF087D75);
    final chartDueColor = PdfColor.fromInt(0xFF6B8CB7);
    pw.Widget legend(PdfColor color, String label) => pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Container(width: 9, height: 9, color: color),
        pw.SizedBox(width: 4),
        pw.Text(label, style: pw.TextStyle(font: regular, fontSize: 9),
            textDirection: pw.TextDirection.rtl),
      ],
    );
    pw.Widget settlementDonut() {
      final counts = [t.fullyPaid, t.partiallyPaid, t.unpaid];
      final labels = ['تسوية كاملة', 'تسوية جزئية', 'دون تسوية مسجلة'];
      final colors = ['#12806B', '#D99A34', '#B64B56'];
      final pdfColors = [PdfColor.fromInt(0xFF12806B), PdfColor.fromInt(0xFFD99A34), PdfColor.fromInt(0xFFB64B56)];
      var angle = -math.pi / 2;
      final paths = <String>[];
      String point(double radius, double a) =>
          '${(50 + radius * math.cos(a)).toStringAsFixed(2)} ${(50 + radius * math.sin(a)).toStringAsFixed(2)}';
      if (t.eligible > 0) {
        for (var i = 0; i < counts.length; i++) {
          if (counts[i] == 0) continue;
          final end = angle + math.pi * 2 * counts[i] / t.eligible;
          final steps = (64 * counts[i] / t.eligible).ceil().clamp(2, 64).toInt();
          final points = [
            for (var k = 0; k <= steps; k++) point(46, angle + (end - angle) * k / steps),
            for (var k = steps; k >= 0; k--) point(29, angle + (end - angle) * k / steps),
          ];
          paths.add('<path fill="${colors[i]}" d="M ${points.join(' L ')} Z"/>');
          angle = end;
        }
      }
      final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100">'
          + (paths.isEmpty ? '<circle cx="50" cy="50" r="37" stroke="#CBD5D9" stroke-width="17" fill="none"/>' : paths.join())
          + '</svg>';
      String rateFor(int n) => CollectionAnalysis.rate(t.eligible == 0 ? null : n * 100 / t.eligible);
      return pw.Inseparable(child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        margin: const pw.EdgeInsets.only(top: 5),
        decoration: pw.BoxDecoration(color: alternateRowColor, border: pw.Border.all(color: borderColor, width: .6)),
        child: pw.Row(children: [
          pw.SizedBox(width: 96, height: 96, child: pw.Stack(alignment: pw.Alignment.center, children: [
            pw.SvgImage(svg: svg, width: 92, height: 92),
            pw.Text('${t.eligible}', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(font: bold, fontSize: 15, color: primaryColor)),
          ])),
          pw.SizedBox(width: 16),
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('وضع تسوية المنتسبين ذوي الاستحقاق', textDirection: pw.TextDirection.rtl, style: pw.TextStyle(font: bold, fontSize: 11, color: primaryColor)),
            for (var i = 0; i < labels.length; i++)
              pw.Row(children: [
                pw.SizedBox(width: 76, child: fixedText(rateFor(counts[i]), style: pw.TextStyle(font: regular, fontSize: 9), align: pw.Alignment.center, forceRtl: false)),
                pw.SizedBox(width: 42, child: pw.Text('${counts[i]}', textAlign: pw.TextAlign.center, textDirection: pw.TextDirection.ltr, style: pw.TextStyle(font: bold, fontSize: 10))),
                pw.Expanded(child: legend(pdfColors[i], labels[i])),
              ]),
          ])),
          pw.Expanded(child: pw.Column(children: [
            pw.Text('نسبة التسوية الكلية أو الجزئية', style: pw.TextStyle(font: regular, fontSize: 9)),
            pw.Text(CollectionAnalysis.rate(t.settlementParticipationRate), textDirection: t.settlementParticipationRate == null ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              style: pw.TextStyle(font: bold, fontSize: 17, color: primaryColor)),
            pw.SizedBox(height: 6),
            pw.Text('متوسط قيمة عملية الاشتراك بالأوقية الجديدة', style: pw.TextStyle(font: regular, fontSize: 9)),
            pw.Text(t.averageOperation?.toStringAsFixed(2) ?? 'غير منطبق',
              textDirection: t.averageOperation == null ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              style: pw.TextStyle(font: bold, fontSize: 16, color: primaryColor)),
          ])),
        ]),
      ));
    }

    pw.Widget districtChart(List<CollectionGroup> groups, {required bool continuation}) {
      final scale = report.districts.fold<int>(1, (m, g) =>
          [m, g.due, g.subscription].reduce((a, b) => a > b ? a : b));
      pw.Widget bar(int value, PdfColor color) => pw.Row(children: [
        pw.SizedBox(width: 280, child: pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(width: 280 * value.clamp(0, scale).toDouble() / scale,
              height: 6, color: color),
        )),
        pw.SizedBox(width: 6),
        pw.SizedBox(width: 56, child: fixedText('$value',
          style: pw.TextStyle(font: regular, fontSize: 9),
          align: pw.Alignment.centerRight, forceRtl: false)),
      ]);
      return pw.Inseparable(child: pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
        heading(continuation ? 'مقارنة المقاطعات (تابع)' : 'مقارنة المستحق والمقبوض حسب المقاطعة'),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceAround, children: [
          legend(chartDueColor, 'المستحق حتى نهاية الفترة'),
          legend(chartCashColor, 'المقبوض خلال الفترة'),
        ]),
        pw.SizedBox(height: 4),
        pw.Row(children: [
          pw.SizedBox(width: 280, child: pw.Column(children: [
            pw.Container(height: .6, color: PdfColors.grey600),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              for (final n in [scale, (scale * .75).round(), (scale * .5).round(), (scale * .25).round(), 0])
                pw.Text('$n', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(font: regular, fontSize: 8)),
            ]),
          ])),
          pw.SizedBox(width: 62),
          pw.Expanded(child: pw.Text('المقاطعة | الوحدة: MRU', textDirection: pw.TextDirection.rtl, style: pw.TextStyle(font: bold, fontSize: 8))),
        ]),
        for (final g in groups)
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(vertical: 3),
            child: pw.Row(children: [
              pw.Expanded(child: pw.Column(children: [
                bar(g.due, chartDueColor), pw.SizedBox(height: 3), bar(g.subscription, chartCashColor),
              ])),
              pw.SizedBox(width: 10),
              pw.SizedBox(width: 150, child: fixedText(g.name, style: pw.TextStyle(font: regular,fontSize: 9),
                align: pw.Alignment.centerRight, forceRtl: true)),
            ]),
          ),
      ]));
    }

    pw.Widget monthlyChart(List<CollectionGroup> groups) {
      final scale = groups.fold<int>(1, (m, g) => g.subscription > m ? g.subscription : m);
      return pw.Inseparable(child: pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
        heading('التطور الشهري للمقبوضات'),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: [legend(chartCashColor, 'الاشتراكات المقبوضة'), pw.SizedBox(width: 12), pw.Text('MRU', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(font: regular, fontSize: 9))]),
        pw.SizedBox(height: 5),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.SizedBox(width: 49, child: pw.Column(children: [
            pw.SizedBox(height: 82, child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              for (final n in [scale, (scale * 2 / 3).round(), (scale / 3).round(), 0])
                pw.Text('$n', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(font: regular, fontSize: 8)),
            ])),
            pw.SizedBox(height: 14),
          ])),
          pw.Expanded(child: pw.Column(children: [
            pw.Container(decoration: const pw.BoxDecoration(border: pw.Border(left: pw.BorderSide(color: PdfColors.grey600), bottom: pw.BorderSide(color: PdfColors.grey600))),
              child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                for (final g in groups)
                  pw.Expanded(child: pw.SizedBox(height: 82, child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
                    fixedText('${g.subscription}', style: pw.TextStyle(font: regular, fontSize: 8), align: pw.Alignment.center, forceRtl: false),
                    pw.SizedBox(height: 2),
                    pw.Container(width: 14, height: 66 * g.subscription.clamp(0, scale).toDouble() / scale, color: chartCashColor),
                  ]))),
              ])),
            pw.Row(children: [
              for (final g in groups)
                pw.Expanded(child: pw.SizedBox(height: 14, child: fixedText(g.name, style: pw.TextStyle(font: regular, fontSize: 8), align: pw.Alignment.center, forceRtl: false))),
            ]),
          ])),
        ]),
        if (groups.any((g) => g.subscription < 0))
          paragraph('تُعرض القيم السالبة رقميًا فقط؛ لا تمثلها الأعمدة الموجبة.', size: 8),
      ]));
    }
    // Keep the final debt table (last five rows at most) and approval on
    // the same physical page. Long year ranges may continue earlier,
    // but the final rows and total are never separated from the seals.
    const debtHeaders = [
      'السنة',
      'المستحق',
      'المسوّى حتى تاريخ التقرير',
      'الديون المتبقية',
    ];
    final debtRows = <List<String>>[
      ...report.debtYears.map(
        (g) => [g.name, '${g.due}', '${g.settled}', '${g.remaining}'],
      ),
      if (report.debtYears.length > 1)
        ['الإجمالي', '${t.cumulativeDue}', '${t.cumulativeSettled}', '${t.cumulativeDebt}'],
    ];
    final earlierDebtRows = (debtRows.length - 5).clamp(0, debtRows.length).toInt();
    final ranked = report.ranked;
    final noDue = report.institutions.where((g) => g.due == 0).toList();
    final dueGroups = [
      ...ranked,
      ...report.institutions.where((g) => !g.known && g.due > 0),
    ];
    final dueSubtotal = CollectionGroup.subtotal('إجمالي المؤسسات ذات الاستحقاق', dueGroups);
    final noDueSubtotal = CollectionGroup.subtotal('إجمالي المؤسسات دون استحقاق', noDue);
    final noDueHeaders = ['المؤسسة', 'المقاطعة', 'المنتسبون المسجلون', 'سبب عدم الاستحقاق', 'المقبوض', 'العمليات', if (showPriorDebt) 'الدين التراكمي'];
    final noDueRows = <List<String>>[
      for (final g in noDue) [g.name, g.district,
        report.populationComplete ? '${g.registeredMembers}' : 'غير متاح',
        report.populationComplete ? g.noDueReason : 'غير محدد في كشف المقاطعة',
        '${g.subscription}', '${g.receipts}', if (showPriorDebt) '${g.cumulativeDebt}'],
    ];
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.symmetric(horizontal: 28, vertical: 21),
        maxPages: 150,
        textDirection: pw.TextDirection.rtl,
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        header: (_) => reportHeader(),
        footer: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 4),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: borderColor)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                state,
                textDirection: pw.TextDirection.rtl,
                style: pw.TextStyle(font: regular, fontSize: 8),
              ),
              pw.Text(
                'صفحة ${ctx.pageNumber} من ${ctx.pagesCount}',
                textDirection: pw.TextDirection.rtl,
                style: pw.TextStyle(font: regular, fontSize: 8),
              ),
            ],
          ),
        ),
        build: (_) => [
          paragraph(
            'الفترة: ${report.period}  |  جميع المبالغ بالأوقية الجديدة (MRU)  |  $state',
          ),
          paragraph(
            'المصدر: ${report.source}  |  العمليات المحلية المعلقة: ${report.pending}',
            size: 9,
          ),
          pw.Row(
            children: [
              summaryCard(
                'الاشتراكات المقبوضة خلال الفترة',
                '${t.subscription}',
              ),
              summaryCard('المستحق التراكمي', '${t.due}'),
              summaryCard('المسوّى التراكمي', '${t.settled}'),
              summaryCard(
                showPriorDebt ? 'متبقي السنة' : 'الرصيد المتبقي منذ 2026',
                '${t.remaining}',
              ),
              if (showPriorDebt)
                summaryCard('ديون منذ 2026', '${t.cumulativeDebt}'),
              summaryCard(
                'نسبة التسوية',
                CollectionAnalysis.rate(t.collectionRate),
              ),
            ],
          ),
          settlementDonut(),
          pw.NewPage(freeSpace: 112),
          heading('1. الملخص التنفيذي والتحليل الإحصائي'),
          ...report.findings.map((line) => paragraph(line)),
          if (ranked.isNotEmpty) ...[
            pw.NewPage(freeSpace: 112),
            heading('مؤشرات مختارة بحسب البيانات الأصلية'),
            table(['المؤشر', 'المؤسسة', 'المقاطعة', 'القيمة'], [
              ['من الأعلى تسوية', ranked.first.name, ranked.first.district, CollectionAnalysis.rate(ranked.first.collectionRate)],
              ['من الأدنى تسوية', ranked.last.name, ranked.last.district, CollectionAnalysis.rate(ranked.last.collectionRate)],
              if (report.zeroCash.isNotEmpty)
                ['أكبر استحقاق بين المؤسسات صفرية المقبوضات', report.zeroCash.first.name, report.zeroCash.first.district, '${report.zeroCash.first.due} MRU']
              else if (report.lowestCashTies.isNotEmpty)
                ['أكبر استحقاق بين الأدنى قبضاً', report.lowestCashTies.first.name, report.lowestCashTies.first.district, '${report.lowestCashTies.first.due} MRU'],
            ], names: const {0,1,2}, weights: const {0:3.3,1:2.8,2:1.6}),
          ],
          pw.NewPage(freeSpace: 112),
          heading('2. توزيع التحصيل حسب المقاطعات'),
          table(['المقاطعة', ...metricHeaders], [
            ...report.districts.map(districtStat),
            if (report.districts.length > 1) districtStat(t),
          ]),
          pw.NewPage(freeSpace: 112),
          heading('وضع تسوية المنتسبين ذوي الاستحقاق حسب المقاطعة'),
          table(['المقاطعة', 'ذوو الاستحقاق', 'تسوية كاملة', 'تسوية جزئية', 'دون تسوية مسجلة'], [
            for (final g in [...report.districts, t])
              [g.name, '${g.eligible}', '${g.fullyPaid}', '${g.partiallyPaid}', '${g.unpaid}'],
          ]),
          paragraph('التصنيف بحسب ما سُوّي من مستحقات السنة المختارة حتى تاريخ التقرير؛ وليس عدد الدفعات أو الديون السابقة.', size: 8.8),
          for (var i = 0; i < report.districts.length; i += 8)
            districtChart(report.districts.skip(i).take(8).toList(), continuation: i > 0),
          if (report.districts.any((g) => g.subscription < 0))
            paragraph('تُعرض المقبوضات السالبة رقميًا فقط؛ لا تمثلها الأعمدة الموجبة.', size: 8),
          pw.NewPage(freeSpace: 112),
          heading('3. المؤسسات الأعلى التزاماً بحسب نسبة التسوية (أبرز 5)'),
          if (ranked.isEmpty)
            paragraph('لا توجد مؤسسة ذات استحقاق صالح للمقارنة.')
          else
            institutionTable(ranked.take(5).toList()),
          pw.NewPage(freeSpace: 112),
          heading('4. المؤسسات الأدنى في نسبة التسوية (أبرز 5)'),
          if (ranked.isEmpty)
            paragraph('لا توجد مؤسسة ذات استحقاق صالح للمقارنة.')
          else
            institutionTable(ranked.reversed.take(5).toList()),
          pw.NewPage(freeSpace: 112),
          heading('5. أعلى الديون المتبقية وأولويات المتابعة'),
          if (report.debtPriority.isEmpty)
            paragraph('لا توجد مؤسسة ذات متأخرات مسجلة.')
          else
            table(['المؤسسة', 'المقاطعة', 'متبقي السنة', if (showPriorDebt) 'الدين التراكمي', 'ممثل المؤسسة', 'حالة التواصل'], [
              for (final g in report.debtPriority.take(5))
                [g.name, g.district, '${g.remaining}', if (showPriorDebt) '${g.cumulativeDebt}',
                 report.followups.representativeFor(g.id), report.followups.statusFor(g.id)],
            ], names: {0,1, showPriorDebt ? 4 : 3, showPriorDebt ? 5 : 4},
              weights: showPriorDebt ? const {0: 2.6, 1:1.5,4:2.5,5:2.2} : const {0:2.6,1:1.5,3:2.5,4:2.2}),
          if (report.debtPriority.isNotEmpty)
            paragraph('المبالغ بالأوقية الجديدة. أكبر خمس أولويات حسب الدين التراكمي منذ 2026. تُعرض أسماء الممثلين وحالة التواصل المسجلة؛ ولا يعني غياب التوثيق عدم التواصل.', size: 8.5),
          pw.NewPage(freeSpace: 112),
          heading('6. الكشف الكامل للمؤسسات ذات الاستحقاق'),
          institutionTable([...dueGroups, dueSubtotal]),
          if (noDue.isNotEmpty) ...[
            pw.NewPage(freeSpace: 112),
            heading('المؤسسات دون استحقاق في السنة المختارة'),
            paragraph('عددها ${noDue.length}؛ لا تدخل في ترتيب الالتزام. إجمالي مقبوضاتها ${noDueSubtotal.subscription} MRU عبر ${noDueSubtotal.receipts} عمليات.'
                + (showPriorDebt ? ' الديون المتراكمة في هذه المجموعة: ${noDueSubtotal.cumulativeDebt} MRU.' : ''), size: 9),
            table(noDueHeaders, noDueRows,
              names: const {0, 1, 3}, weights: const {0:2.8, 1:1.5, 2:1.15, 3:3.3}, rowHeight: 17),
          ],
          paragraph('إجمالي المقبوضات لجميع المؤسسات: ${t.subscription} MRU، وإجمالي المستحقات: ${t.due} MRU.', size: 9),
          pw.NewPage(freeSpace: 112),
          heading('7. التوزيع الشهري للاشتراكات'),
          table(
            [
              'الشهر',
              'العمليات',
              'اشتراكات مقبوضة',
              'مستحق الشهر',
              'مسوّى حتى نهاية التقرير',
              'متبقي الشهر',
              'تاريخ غير مثبت',
              'التغير عن الشهر السابق',
            ],
            [
              ...report.months.asMap().entries.map(
                (e) => [
                  e.value.name,
                  '${e.value.receipts}',
                  '${e.value.subscription}',
                  '${e.value.due}',
                  '${e.value.settled}',
                  '${e.value.remaining}',
                  '${e.value.undated}',
                  report.previousMonthChange(e.key)?.toString() ?? 'غير منطبق',
                ],
              ),
              [
                'الإجمالي',
                '${t.receipts}',
                '${t.subscription}',
                '${report.months.fold<int>(0, (s, g) => s + g.due)}',
                '${report.months.fold<int>(0, (s, g) => s + g.settled)}',
                '${report.months.fold<int>(0, (s, g) => s + g.remaining)}',
                '${t.undated}',
                'غير منطبق',
              ],
            ],
          ),
          if (report.months.isNotEmpty) monthlyChart(report.months),
          pw.NewPage(freeSpace: 112),
          heading('8. كشف عمليات الاشتراكات المقبوضة'),
          if (districtScope != null || !report.operationDetailsAvailable)
            paragraph('كشف العمليات الفردية غير متاح ضمن نطاق هذا التقرير؛ وتبقى المجاميع أعلاه حسب البيانات المصرح بها.')
          else ...[
            paragraph('المبالغ هي مكوّن الاشتراك الشهري فقط. رمز العملية يطابق مرجع الوصل في النظام، ولا يُثبت صدور وصل مطبوع. تاريخ التبويب التقديري مميّز صراحةً.', size: 8.5),
            table(['تاريخ القبض', 'المؤسسة', 'المقاطعة', 'المنتسب', 'المبلغ', 'طريقة الدفع', 'رقم الوصل / رمز العملية'], [
              for (final op in report.operations) [op.dateLabel, op.institutionName, op.districtName, op.memberName,
                '${op.amount}', op.method, op.receiptNumber],
              ['الإجمالي', '', '', '', '${t.subscription}', '', '${t.receipts} عمليات'],
            ], names: const {1,2,3,5,6}, weights: const {0:1.55,1:2.25,2:1.45,3:2.55,4:1,5:1.25,6:3}, rowHeight: 18),
            if (report.populationComplete)
              paragraph('المنتسبون المؤرشفون: ${t.archivedMembers}؛ عدد عملياتهم: ${t.archivedReceipts}؛ اشتراكاتهم المقبوضة بالأوقية الجديدة: ${t.archivedSubscription}. لا يدخل المؤرشفون في مقام نسبة التسوية.', size: 9),
          ],
          pw.NewPage(freeSpace: 112),
          heading('9. توصيات المتابعة'),
          ...report.recommendations.asMap().entries.map(
            (e) => paragraph('${e.key + 1}. ${e.value}'),
          ),
          pw.NewPage(freeSpace: 112),
          heading('10. المنهجية وحدود الاستدلال'),
          paragraph(report.methodology, size: 9),
          paragraph('تُنقل أسماء المؤسسات والمقاطعات من السجلات الأصلية كما هي دون تعديل أو اختصار آلي.', size: 9),
          paragraph(
            districtScope != null
                ? 'الأرقام من كشف المقاطعة المقيد بصلاحية الحساب على الخادم؛ لا تشمل المؤسسات التي لا يظهر لها منتسب في الكشف أو الدفعات غير المرتبطة.'
                : 'البيانات السحابية تُقرأ عبر صفحات متتابعة ولا تمثل لقطة خادم ذرية؛ يعكس التقرير السجلات المرئية للحساب وقت القراءة.',
            size: 9,
          ),
          if (earlierDebtRows > 0) ...[
            pw.NewPage(freeSpace: 100),
            heading('11. الديون حسب سنة الاستحقاق منذ 2026'),
            table(debtHeaders, debtRows.take(earlierDebtRows).toList()),
          ],
          pw.Inseparable(
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                heading(earlierDebtRows > 0
                    ? '11. الديون حسب سنة الاستحقاق منذ 2026 (تابع)'
                    : '11. الديون حسب سنة الاستحقاق منذ 2026'),
                table(debtHeaders, debtRows.skip(earlierDebtRows).toList()),
                heading('12. الاعتماد الإداري'),
                if (districtScope != null) ...[
                  paragraph(
                    'صادر ضمن نطاق المقاطعة المصرّح به. لا يحمل أختام المكتب الجهوي، ولا يتضمن بيانات فردية.',
                  ),
                ] else if (stamped) ...[
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final seal in seals)
                        pw.Image(seal, width: 38 * PdfPageFormat.mm,
                          height: 38 * PdfPageFormat.mm, fit: pw.BoxFit.contain),
                    ],
                  ),
                ] else ...[
                  paragraph(
                    'لم تتحقق جميع شروط وضع الأختام الثلاثة (الصلاحية، النطاق الجهوي، اكتمال البيانات والمزامنة، وتفعيل الأختام). هذه النسخة غير معتمدة.',
                  ),
                  _buildSignatures(organization: org, regular: regular, bold: bold),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    if (!authorized()) throw StateError('تغيّرت صلاحية التصدير.');
    return doc.save();
  }


  Future<void> exportCsv({
    required String fileName,
    required List<String> headers,
    required List<List<String>> rows,
    List<String>? totalsRow,
  }) async {
    final csv = const ListToCsvConverter().convert([
      headers,
      ...rows,
      if (totalsRow != null) totalsRow,
    ]);

    final bytes = [
      0xEF,
      0xBB,
      0xBF, // UTF-8 BOM
      ...utf8.encode(csv),
    ];

    await deliverFile(fileName, bytes, text: fileName);
  }
}

// =================================================================
// نماذج البيانات
// =================================================================

class _OrganizationInfo {
  final String name;
  final String shortName;
  final String? organizationSecretary;
  final String? financeSecretary;
  final String? regionalCaptain;

  const _OrganizationInfo({
    required this.name,
    required this.shortName,
    this.organizationSecretary,
    this.financeSecretary,
    this.regionalCaptain,
  });
}

class ReportSummaryCard {
  final String title;
  final String value;
  final String? subtitle;
  final PdfColor? accentColor;

  const ReportSummaryCard({
    required this.title,
    required this.value,
    this.subtitle,
    this.accentColor,
  });
}

class ReportStrategicSection {
  final String title;
  final String diagnosis;
  final List<String> recommendations;

  const ReportStrategicSection({
    required this.title,
    required this.diagnosis,
    this.recommendations = const [],
  });
}

class ReportTableSection {
  final String title;
  final String? note;
  final List<String> headers;
  final List<List<String>> rows;
  final List<String>? totalsRow;

  const ReportTableSection({
    required this.title,
    this.note,
    required this.headers,
    required this.rows,
    this.totalsRow,
  });
}

class ReportGroupedListSection {
  final String groupTitle;
  final List<Map<String, String>> rows;

  const ReportGroupedListSection({
    required this.groupTitle,
    required this.rows,
  });
}
