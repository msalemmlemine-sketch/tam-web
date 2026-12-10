import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/xlsx_report_export.dart';

void main() {
  test('encodes RTL xlsx with numeric totals and unmodified identifiers', () {
    final bytes = const XlsxReportExport().build(
      headers: ['التاريخ', 'الاسم', 'الهاتف', 'المبلغ'],
      rows: [
        ['2026-01-03', '=اسم', '000123', '80'],
        ['2026-01-09', 'اسم آخر', '000124', '20'],
      ],
      totalsRow: ['', 'الإجمالي', '', '100'],
      numericColumns: {3},
      rightmostColumn: 1,
    );
    final sheet = Excel.decodeBytes(bytes)['التقرير'];
    final zip = ZipDecoder().decodeBytes(bytes);
    final xml = String.fromCharCodes(zip.files
        .firstWhere((f) =>
            f.name.startsWith('xl/worksheets/sheet') && f.name.endsWith('.xml'))
        .content as List<int>);
    expect(xml, contains('rightToLeft="1"'));
    expect(sheet.rows[0][0]?.value, TextCellValue('الاسم'));
    expect(sheet.rows[1][0]?.value, TextCellValue('=اسم'));
    expect(sheet.rows[1][2]?.value, TextCellValue('000123'));
    expect(sheet.rows[1][3]?.value, IntCellValue(80));
    expect(sheet.rows[3][3]?.value, IntCellValue(100));
  });
}
