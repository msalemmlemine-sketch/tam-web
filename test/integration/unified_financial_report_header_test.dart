import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/export_service.dart';
import 'test_helper.dart';

void main() {
  test('both finance PDFs use verified collection phone and reject bad values',
      () async {
    final db = await openFreshTestDatabase();
    try {
      final service = ExportService();
      const names = ['تقرير المتأخرات', 'كشف الدفعات'];
      for (var i = 0; i < names.length; i++) {
        final bytes = await service.buildPdfTable(
          title: names[i],
          headers: ['الاسم', 'المبلغ'],
          rows:
              List.generate(i == 0 ? 50 : 2, (n) => ['منتسب تجريبي $n', '100']),
          includeCollectionHeader: true,
          loadCollectionPhone: () async => '22222222',
        );
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        if (Platform.environment['TAM_HEADER_QA'] case final prefix?) {
          await File('$prefix-$i.pdf').writeAsBytes(bytes);
        }
      }
      await expectLater(
          service.buildPdfTable(
            title: names.first,
            headers: ['الاسم'],
            rows: [],
            includeCollectionHeader: true,
            loadCollectionPhone: () async => null,
          ),
          throwsStateError);
    } finally {
      await closeTestDatabase(db);
    }
  });
}
