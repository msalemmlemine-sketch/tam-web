import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/export_service.dart';

import 'test_helper.dart';

void main() {
  late Directory temp;
  var canInspectPdf = false;

  setUpAll(() async {
    try {
      final process = await Process.run('pdftotext', ['-v']);
      canInspectPdf = process.exitCode == 0;
    } on ProcessException {
      // The report still builds where Poppler is not installed.
    }
  });

  setUp(() async => temp = await openFreshTestDatabase());
  tearDown(() async => closeTestDatabase(temp));

  Future<Map<String, double>> positions(List<int> bytes, String name) async {
    final file = await File('${temp.path}/$name.pdf').writeAsBytes(bytes);
    expect(bytes.length, greaterThan(1000));
    final positions = <String, double>{};
    if (canInspectPdf) {
      final output = await Process.run('pdftotext', ['-bbox', file.path, '-']);
      expect(output.exitCode, 0);
      final elements = RegExp(
        r'<word xMin="([0-9.]+)" yMin="([0-9.]+)" xMax="([0-9.]+)"[^>]+>([^<]+)</word>',
      );
      for (final match in elements.allMatches(output.stdout as String)) {
        final left = double.parse(match.group(1)!);
        final right = double.parse(match.group(3)!);
        positions[match.group(4)!] = (left + right) / 2;
      }
    }
    return positions;
  }

  test('member roster PDF puts the name column to the right of ID fields',
      () async {
    final bytes = await ExportService().buildPdfGroupedList(
      title: 'تقرير المنتسبين التجريبي',
      groups: const [
        ReportGroupedListSection(
          groupTitle: 'مؤسسة اختبار',
          rows: [
            {
              'name': 'محمد MEMBERMARK',
              'guide': 'GUIDEMARK',
              'cardNo': 'CARDMARK',
              'phone': 'PHONEMARK',
              'notes': 'NOTEMARK',
            },
          ],
        ),
      ],
    );
    final x = await positions(bytes, 'registry');
    if (canInspectPdf) {
      expect(x['MEMBERMARK'], greaterThan(x['GUIDEMARK']!));
      expect(x['GUIDEMARK'], greaterThan(x['CARDMARK']!));
      expect(x['CARDMARK'], greaterThan(x['PHONEMARK']!));
      expect(x['PHONEMARK'], greaterThan(x['NOTEMARK']!));
    }
  });

  test('cash ledger PDF rightmost name and totals share physical columns',
      () async {
    final bytes = await ExportService().buildPdfTable(
      title: 'كشف دفعات',
      headers: const [
        'التاريخ',
        'المنتسب',
        'المقاطعة',
        'المؤسسة',
        'طريقة الدفع',
        'المرجع',
        'الاشتراك',
        'البطاقة',
        'الإجمالي',
      ],
      rows: const [
        [
          'DATEMARK',
          'محمد MEMBERMARK',
          'DISTMARK',
          'INSTMARK',
          'PAYMARK',
          'REFMARK',
          '101',
          '202',
          '303'
        ],
      ],
      totalsRow: const ['', 'الإجمالي', '', '', '', '', '111', '222', '333'],
      rightmostColumn: 1,
    );
    final x = await positions(bytes, 'ledger');
    if (canInspectPdf) {
      final physical = [
        '303',
        '202',
        '101',
        'REFMARK',
        'PAYMARK',
        'INSTMARK',
        'DISTMARK',
        'DATEMARK',
        'MEMBERMARK'
      ].map((word) => x[word]!).toList();
      expect(physical, orderedEquals([...physical]..sort()));
      expect(x['111'], closeTo(x['101']!, 2));
      expect(x['222'], closeTo(x['202']!, 2));
      expect(x['333'], closeTo(x['303']!, 2));
    }
  });
}
