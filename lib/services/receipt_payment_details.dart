import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The authenticated receipt supplies the authorized collection number.
/// Never derive a payment destination from a member's profile or phone.
class ReceiptPaymentDetails {
  static const _providers = <(String, String)>[
    ('bankily', 'بنكيلي'),
    ('masrifi', 'مصرفي'),
    ('sedad', 'السداد'),
  ];
  final String? _collectionNumber;
  final List<(String, pw.ImageProvider?)> _rows;
  ReceiptPaymentDetails._(this._rows, this._collectionNumber);

  static String? approvedNumber(String value) {
    final digits = value.trim().replaceAll(RegExp(r'[ -]'), '');
    return RegExp(r'^(?:\+222)?[234][0-9]{7}$').hasMatch(digits)
        ? digits
        : null;
  }

  static Future<ReceiptPaymentDetails> load({String? collectionPhone}) async {
    return ReceiptPaymentDetails._(
      await Future.wait(
        _providers.map((p) async {
          pw.ImageProvider? icon;
          try {
            final bytes = await rootBundle.load('assets/payment/${p.$1}.png');
            icon = pw.MemoryImage(
              bytes.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              ),
            );
          } on FlutterError {
            // The text label is still available if the optional image is missing.
          }
          return (p.$2, icon);
        }),
      ),
      approvedNumber(collectionPhone ?? '') ??
          approvedNumber(const String.fromEnvironment('TAM_COLLECTION_NUMBER')),
    );
  }

  static const _ink = PdfColor.fromInt(0xff174e43);
  static const _paper = PdfColor.fromInt(0xfff0f7f5);
  static const _line = PdfColor.fromInt(0xffc7dad5);

  pw.Widget documentHeader({
    required String organization,
    required String title,
    String? subtitle,
    pw.ImageProvider? logo,
    required pw.Font bold,
    required pw.Font regular,
  }) =>
      pw.Column(children: [
        pw.Row(children: [
          if (logo != null)
            pw.Image(logo, width: 60, height: 60, fit: pw.BoxFit.contain),
          pw.Expanded(
              child: pw.Text(organization,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(font: bold, fontSize: 16, color: _ink))),
          if (logo != null) pw.SizedBox(width: 60),
        ]),
        pw.SizedBox(height: 8),
        pw.Text(title,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: bold, fontSize: 21, color: _ink)),
        if (subtitle != null) ...[
          pw.SizedBox(height: 4),
          pw.Text(subtitle,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(font: regular, fontSize: 9)),
        ],
        pw.SizedBox(height: 9),
        build(bold, regular),
        pw.SizedBox(height: 12),
      ]);

  pw.Widget build(pw.Font bold, pw.Font regular) => pw.Container(
        decoration: pw.BoxDecoration(
          color: _paper,
          border: pw.Border.all(color: _line, width: .7),
          borderRadius: pw.BorderRadius.circular(8),
        ),
        padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: pw.Column(
          children: [
            pw.Text('أمين المالية: عيسى باب محمد أعمش',
                style: pw.TextStyle(font: regular, fontSize: 12, color: _ink)),
            if (_collectionNumber != null) ...[
              pw.SizedBox(height: 7),
              pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
                pw.Text('رقم التحويل',
                    style: pw.TextStyle(font: bold, fontSize: 12, color: _ink)),
                pw.SizedBox(width: 14),
                pw.Text(_collectionNumber!,
                    textDirection: pw.TextDirection.ltr,
                    style: pw.TextStyle(
                        font: bold,
                        fontSize: 27,
                        color: _ink,
                        letterSpacing: 1.15)),
              ]),
            ],
            pw.SizedBox(height: 11),
            pw.Row(children: [
              for (final (label, icon) in _rows)
                pw.Expanded(
                    child: pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.center,
                        children: [
                      if (icon != null) ...[
                        pw.Image(icon,
                            width: 42, height: 42, fit: pw.BoxFit.contain),
                        pw.SizedBox(width: 7),
                      ],
                      pw.Text(label,
                          style: pw.TextStyle(
                              font: bold, fontSize: 11, color: _ink)),
                    ])),
            ]),
          ],
        ),
      );

  static pw.Widget officeholders(
    pw.Font bold,
    pw.Font regular, {
    String? organizationSecretary,
    String? financeSecretary,
    String? regionalCoordinator,
  }) {
    final roles = [
      ('أمين التنظيم', organizationSecretary),
      ('أمين المالية', financeSecretary),
      ('المنسق الجهوي', regionalCoordinator),
    ];
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < roles.length; index++) ...[
          if (index != 0) pw.SizedBox(width: 10),
          pw.Expanded(
            child: pw.Container(
              constraints: const pw.BoxConstraints(minHeight: 55),
              padding:
                  const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              decoration: pw.BoxDecoration(
                color: _paper,
                border: pw.Border.all(color: _line, width: .7),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Column(children: [
                pw.Text(roles[index].$1,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: bold, fontSize: 11, color: _ink)),
                pw.SizedBox(height: 5),
                pw.Text(roles[index].$2 ?? 'الاسم غير مسجّل',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: regular, fontSize: 10)),
              ]),
            ),
          ),
        ],
      ],
    );
  }
}
