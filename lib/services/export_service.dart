import 'supabase_service.dart';
import 'receipt_payment_details.dart';
import 'dart:convert';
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

  Future<Uint8List> buildPdfTable({
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
    List<String>? totalsRow,
    int rightmostColumn = 0,
    bool includeCollectionHeader = false,
    Future<String?> Function()? loadCollectionPhone,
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
      margin: const pw.EdgeInsets.only(bottom: 10),
      child: pw.Column(
        children: [
          pw.SizedBox(
            height: 43,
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
            padding: const pw.EdgeInsets.symmetric(vertical: 7, horizontal: 10),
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
    pw.Widget heading(String title) => pw.Container(
      margin: const pw.EdgeInsets.only(top: 12, bottom: 5),
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      width: double.infinity,
      decoration: const pw.BoxDecoration(color: tableHeaderColor),
      child: pw.Text(
        title,
        textDirection: pw.TextDirection.rtl,
        style: pw.TextStyle(font: bold, fontSize: 11, color: primaryColor),
      ),
    );
    pw.Widget paragraph(String text, {double size = 10}) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 5),
      child: pw.Text(
        text,
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(font: regular, fontSize: size, lineSpacing: 2),
      ),
    );
    pw.Widget summaryCard(String label, String value) => pw.Expanded(
      child: pw.Container(
        margin: const pw.EdgeInsets.symmetric(horizontal: 3),
        height: 68,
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
    pw.Widget table(List<String> headers, List<List<String>> data) {
      // PDF table columns are physical left-to-right. Reverse entire cells
      // so the entity label is on the right, not the number columns.
      final labelColumn = headers.length - 1;
      if (data.any((row) => row.length != headers.length))
        throw StateError('عدد أعمدة التقرير غير مطابق.');

      return pw.TableHelper.fromTextArray(
        headers: headers.reversed.toList(),
        data: data.map((r) => r.reversed.toList()).toList(),
        columnWidths: {
          for (var i = 0; i < headers.length; i++)
            i: pw.FlexColumnWidth(
              i == labelColumn ? (headers.length > 5 ? 2.5 : 1.4) : 1,
            ),
        },
        headerAlignment: pw.Alignment.center,
        headerAlignments: {labelColumn: pw.Alignment.centerRight},
        cellAlignments: {labelColumn: pw.Alignment.centerRight},
        cellAlignment: pw.Alignment.center,
        headerDirection: pw.TextDirection.rtl,
        tableDirection: pw.TextDirection.rtl,
        border: pw.TableBorder.all(color: borderColor, width: .5),
        headerDecoration: const pw.BoxDecoration(color: tableHeaderColor),
        oddRowDecoration: const pw.BoxDecoration(color: alternateRowColor),
        headerStyle: pw.TextStyle(font: bold, fontSize: 9, color: primaryColor),
        cellStyle: pw.TextStyle(font: regular, fontSize: 9),
        cellHeight: 20,
        headerHeight: 25,
      );
    }

    final statsHeaders = [
      'المؤسسة / المقاطعة',
      'ذوو الاستحقاق',
      'المستحق',
      'المسوّى',
      if (showPriorDebt) 'متبقي السنة' else 'الرصيد المتبقي',
      if (showPriorDebt) 'ديون منذ 2026',
      'التسوية',
      'اشتراكات الفترة',
      'عدد عمليات الاشتراك',
    ];
    List<String> stat(CollectionGroup g) => [
      g.label,
      '${g.eligible}',
      '${g.due}',
      '${g.settled}',
      '${g.remaining}',
      if (showPriorDebt) '${g.cumulativeDebt}',
      CollectionAnalysis.rate(g.collectionRate),
      '${g.subscription}',
      '${g.receipts}',
    ];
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
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.symmetric(horizontal: 32, vertical: 27),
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
            'الفترة: ${report.period}  |  جميع المبالغ بالأوقية  |  $state',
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
          heading('1. الملخص التنفيذي والتحليل الإحصائي'),
          ...report.findings.map((line) => paragraph(line)),
          pw.NewPage(
            freeSpace: (100 + 24 * (report.districts.length + 1))
                .clamp(104, 415)
                .toDouble(),
          ),
          heading('2. توزيع التحصيل حسب المقاطعات'),
          table(statsHeaders, [
            ...report.districts.map(stat),
            if (report.districts.length > 1) stat(t),
          ]),
          pw.NewPage(
            freeSpace: (100 + 24 * (ranked.take(10).length))
                .clamp(104, 415)
                .toDouble(),
          ),
          heading('3. المؤسسات الأعلى التزاماً بحسب نسبة التسوية'),
          if (ranked.isEmpty)
            paragraph('لا توجد مؤسسة ذات استحقاق صالح للمقارنة.')
          else
            table(statsHeaders, ranked.take(10).map(stat).toList()),
          pw.NewPage(
            freeSpace: (100 + 24 * (ranked.take(10).length))
                .clamp(104, 415)
                .toDouble(),
          ),
          heading('4. المؤسسات الأدنى في نسبة التسوية'),
          if (ranked.isEmpty)
            paragraph('لا توجد مؤسسة ذات استحقاق صالح للمقارنة.')
          else
            table(statsHeaders, ranked.reversed.take(10).map(stat).toList()),
          pw.NewPage(
            freeSpace: (100 + 24 * (report.leastCash.take(10).length))
                .clamp(104, 415)
                .toDouble(),
          ),
          heading('5. المؤسسات الأقل دفعاً خلال الفترة'),
          if (ranked.isEmpty)
            paragraph('لا توجد مؤسسة ذات استحقاق صالح للمقارنة.')
          else
            table(statsHeaders, report.leastCash.take(10).map(stat).toList()),
          pw.NewPage(
            freeSpace: (100 + 24 * (report.debtPriority.take(10).length))
                .clamp(104, 415)
                .toDouble(),
          ),
          heading('6. أولويات المتابعة حسب الديون المتراكمة منذ 2026'),
          if (report.debtPriority.isEmpty)
            paragraph('لا توجد مؤسسة ذات متأخرات مسجلة.')
          else
            table(
              statsHeaders,
              report.debtPriority.take(10).map(stat).toList(),
            ),
          pw.NewPage(
            freeSpace: (100 + 24 * (report.institutions.take(3).length + 1))
                .clamp(104, 415)
                .toDouble(),
          ),
          heading('7. الكشف الكامل للمؤسسات'),
          table(statsHeaders, [
            ...ranked.map(stat),
            ...report.institutions
                .where((g) => g.due > 0 && !g.known)
                .map(stat),
            ...noDue.map(stat),
            stat(t),
          ]),
          pw.NewPage(
            freeSpace: (100 + 24 * (report.months.length + 1))
                .clamp(104, 415)
                .toDouble(),
          ),
          heading('8. التوزيع الشهري للاشتراكات'),
          table(
            [
              'الشهر',
              'العمليات',
              'اشتراكات مقبوضة',
              'مستحق الشهر',
              'مسوّى حتى نهاية التقرير',
              'متبقي الشهر',
              'تاريخ غير مثبت',
            ],
            [
              ...report.months.map(
                (g) => [
                  g.name,
                  '${g.receipts}',
                  '${g.subscription}',
                  '${g.due}',
                  '${g.settled}',
                  '${g.remaining}',
                  '${g.undated}',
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
              ],
            ],
          ),
          pw.NewPage(freeSpace: 180),
          heading('9. توصيات المتابعة'),
          ...report.recommendations.asMap().entries.map(
            (e) => paragraph('${e.key + 1}. ${e.value}'),
          ),
          pw.NewPage(freeSpace: 190),
          heading('10. المنهجية وحدود الاستدلال'),
          paragraph(report.methodology, size: 9),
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
                      for (var i = 0; i < seals.length; i++)
                        pw.Column(
                          mainAxisAlignment: pw.MainAxisAlignment.center,
                          children: [
                            pw.Image(
                              seals[i],
                              width: 36 * PdfPageFormat.mm,
                              height: 36 * PdfPageFormat.mm,
                              fit: pw.BoxFit.contain,
                            ),
                            pw.SizedBox(height: 7),
                            pw.Text(
                              ['المنسق الجهوي', 'أمين التنظيم', 'أمين المالية'][i],
                              textDirection: pw.TextDirection.rtl,
                              style: pw.TextStyle(
                                font: bold,
                                fontSize: 11,
                                color: primaryColor,
                              ),
                            ),
                            pw.SizedBox(height: 3),
                            pw.Text(
                              names[i]!,
                              textDirection: pw.TextDirection.rtl,
                              style: pw.TextStyle(font: regular, fontSize: 10),
                            ),
                          ],
                        ),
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
