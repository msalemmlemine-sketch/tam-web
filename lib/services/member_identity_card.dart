import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class MemberIdentityCard {
  const MemberIdentityCard({
    required this.name,
    required this.number,
    required this.institution,
    this.district = 'غير مسجّلة',
  });

  final String name, number, institution, district;
  MemberIdentityCard withNumber(String serial) => MemberIdentityCard(
    name: name,
    number: serial,
    institution: institution,
    district: district,
  );

  static const unionName = 'نقابة تحالف أساتذة موريتانيا';
  static const cardTitle = 'بطاقة عضوية';
  static const regionalNotice = 'هذه البطاقة خاصة بمنسقية البراكنة';
  static const verificationNote = 'رمز التحقق يعرض حالة البطاقة فقط.';
  static const _green = PdfColor.fromInt(0xff0e513c);
  static const _gold = PdfColor.fromInt(0xffaa853b);
  static const _lightGold = PdfColor.fromInt(0xffd7ba77);
  static const _paper = PdfColor.fromInt(0xfffffcf1);
  static const _mint = PdfColor.fromInt(0xffedf2e8);
  static const _ink = PdfColor.fromInt(0xff163d30);

  Future<Uint8List> toPdf({
    Uint8List? portrait,
    String? printedQr,
    bool preview = false,
  }) async {
    final plain = pw.Font.ttf(
      await rootBundle.load('assets/fonts/arabic_regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/arabic_bold.ttf'),
    );
    final bytes = await rootBundle.load('assets/icon.png');
    final emblem = pw.MemoryImage(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    final doc = pw.Document(title: 'APM | Carte de membre', creator: 'TAM');
    const format = PdfPageFormat(
      85.6 * PdfPageFormat.mm,
      54 * PdfPageFormat.mm,
    );
    pw.TextStyle style(double size, PdfColor color, [bool strong = false]) =>
        pw.TextStyle(font: strong ? bold : plain, fontSize: size, color: color);
    pw.Widget text(
      String t,
      double size, {
      PdfColor color = _ink,
      bool heavy = false,
      int lines = 1,
    }) => pw.Text(
      t,
      style: style(size, color, heavy),
      maxLines: lines,
      overflow: pw.TextOverflow.clip,
    );
    pw.Widget french(
      String t,
      double size, {
      PdfColor color = _green,
      bool heavy = false,
    }) => pw.Text(
      t,
      textDirection: pw.TextDirection.ltr,
      style: style(size, color, heavy),
      maxLines: 1,
      overflow: pw.TextOverflow.clip,
    );
    pw.Widget background() => pw.CustomPaint(
      size: PdfPoint(format.width, format.height),
      painter: (g, s) {
        g.setFillColor(_paper);
        g.drawRect(0, 0, s.x, s.y);
        g.fillPath();
        void shape(PdfColor color, List<PdfPoint> points) {
          g.setFillColor(color);
          g.moveTo(points.first.x, points.first.y);
          for (final p in points.skip(1)) {
            g.lineTo(p.x, p.y);
          }
          g.closePath();
          g.fillPath();
        }

        for (final o in [
          const PdfPoint(0, 0),
          PdfPoint(s.x, 0),
          PdfPoint(0, s.y),
          PdfPoint(s.x, s.y),
        ]) {
          final sx = o.x == 0 ? 1.0 : -1.0;
          final sy = o.y == 0 ? 1.0 : -1.0;
          PdfPoint t(double x, double y) =>
              PdfPoint(o.x + x * sx, o.y + y * sy);
          shape(_green, [t(0, 0), t(33, 0), t(0, 30)]);
          g.setStrokeColor(_lightGold);
          g.setLineWidth(.55);
          g.drawLine(t(19, 0).x, t(19, 0).y, t(0, 19).x, t(0, 19).y);
          g.strokePath();
        }
        g.setStrokeColor(_gold);
        g.setLineWidth(.8);
        g.drawRect(6, 6, s.x - 12, s.y - 12);
        g.strokePath();
        g.setStrokeColor(_green);
        g.setLineWidth(.28);
        g.drawRect(8.3, 8.3, s.x - 16.6, s.y - 16.6);
        g.strokePath();
        g.setStrokeColor(_green);
        g.setLineWidth(2.3);
        g.moveTo(8, s.y - 52);
        g.curveTo(s.x * .26, s.y - 64, s.x * .74, s.y - 64, s.x - 8, s.y - 52);
        g.strokePath();
        g.setStrokeColor(_lightGold);
        g.setLineWidth(1.6);
        g.moveTo(8, s.y - 55);
        g.curveTo(s.x * .27, s.y - 67, s.x * .73, s.y - 67, s.x - 8, s.y - 55);
        g.strokePath();
      },
    );
    pw.Widget title({required bool front}) => pw.SizedBox(
      height: 41,
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        children: [
          if (front) ...[
            pw.Image(emblem, width: 32, height: 32),
            pw.SizedBox(width: 6),
          ],
          pw.Expanded(
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                text(unionName, front ? 11.5 : 13.5, heavy: true),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  children: [
                    french('APM', 8.8, color: _gold, heavy: true),
                    pw.SizedBox(width: 4),
                    french(
                      'Alliance des Professeurs de Mauritanie',
                      front ? 6.4 : 7.0,
                      heavy: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    pw.Widget banner(String words) => pw.Center(
      child: pw.Container(
        height: 15,
        width: 119,
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.symmetric(horizontal: 12),
        decoration: pw.BoxDecoration(
          color: _green,
          border: pw.Border.all(color: _lightGold, width: .9),
        ),
        child: text(words, 8.5, color: PdfColors.white, heavy: true),
      ),
    );
    pw.Widget field(String label, String value) {
      final font = value.runes.length > 42
          ? 6.6
          : value.runes.length > 30
          ? 7.4
          : 8.2;
      return pw.SizedBox(
        height: 14,
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.SizedBox(width: 43, child: text(label, 7.3, heavy: true)),
            pw.Expanded(
              child: pw.Container(
                height: 13,
                alignment: pw.Alignment.centerRight,
                padding: const pw.EdgeInsets.symmetric(horizontal: 4),
                decoration: pw.BoxDecoration(
                  color: PdfColors.white,
                  border: pw.Border.all(color: _lightGold, width: .42),
                ),
                child: RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(value)
                    ? french(value, font, heavy: true)
                    : text(value, font, heavy: true),
              ),
            ),
          ],
        ),
      );
    }

    pw.Widget frontBody() => pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Expanded(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              field('الاسم الكامل', name),
              field('المؤسسة', institution),
              field('المقاطعة', district),
              field('رقم البطاقة', number),
            ],
          ),
        ),
        pw.SizedBox(width: 8),
        pw.Container(
          width: 49,
          height: 60,
          padding: const pw.EdgeInsets.all(2),
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            border: pw.Border.all(color: _gold, width: 1),
          ),
          child: portrait == null
              ? pw.Container(
                  color: _mint,
                  alignment: pw.Alignment.center,
                  child: text('الصورة', 7.5, color: _green),
                )
              : pw.Image(pw.MemoryImage(portrait), fit: pw.BoxFit.cover),
        ),
      ],
    );
    // The rear QR and logo are fixed to the physical card. A flex column
    // can be omitted by the PDF renderer when footer text grows.
    pw.Widget rearQr() => pw.Container(
      width: 51,
      height: 51,
      padding: const pw.EdgeInsets.all(6),
      alignment: pw.Alignment.center,
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        border: pw.Border.all(color: _gold, width: .8),
      ),
      child: printedQr == null
          ? pw.Center(child: text('يضاف عند التفعيل', 6.1, color: _green))
          : pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: printedQr,
              drawText: false,
              width: 38,
              height: 38,
            ),
    );
    for (final front in [true, false]) {
      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          theme: pw.ThemeData.withFont(base: plain, bold: bold),
          build: (_) => pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Stack(
              children: [
                background(),
                pw.Positioned.fill(
                  top: 9,
                  bottom: 9,
                  left: 13,
                  right: 13,
                  child: pw.Column(
                    children: [
                      title(front: front),
                      banner(front ? cardTitle : 'بطاقة عضوية رسمية'),
                      pw.SizedBox(height: 5),
                      pw.Expanded(child: front ? frontBody() : pw.SizedBox()),
                      if (!front)
                        text(
                          'استقلالية · شراكة · نضال',
                          6.7,
                          color: _green,
                          heavy: true,
                        ),
                      text(
                        front && preview
                            ? '$regionalNotice · معاينة'
                            : regionalNotice,
                        7.0,
                        color: _green,
                        heavy: true,
                      ),
                    ],
                  ),
                ),
                if (!front) ...[
                  pw.Positioned(left: 47, top: 69, child: rearQr()),
                  pw.Positioned(
                    left: 149,
                    top: 69,
                    child: pw.Image(
                      emblem,
                      width: 52,
                      height: 52,
                      fit: pw.BoxFit.contain,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    return doc.save();
  }
}
