import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/statement_reconciliation.dart';

List<int> workbook(CellValue reference, CellValue date, CellValue amount) {
  final excel = Excel.createExcel();
  final sheet = excel[excel.getDefaultSheet()!];
  sheet.appendRow([TextCellValue('reference'), TextCellValue('date'), TextCellValue('amount')]);
  sheet.appendRow([reference, date, amount]);
  return excel.encode()!;
}

void main() {
  test('typed XLSX preserves a zero-padded reference and cash date', () {
    final rows = parseTransferWorkbook(workbook(
      TextCellValue('00019'), DateCellValue.fromDateTime(DateTime(2026, 12, 14)),
      DoubleCellValue(125.20),
    ));
    expect(rows.single.reference, '00019');
    expect(rows.single.date, '2026-12-14');
    expect(rows.single.minor, 12520);
  });

  test('never guesses lost leading zeroes or evaluates amount formulas', () {
    expect(() => parseTransferWorkbook(workbook(
      IntCellValue(19), TextCellValue('2026-12-14'), IntCellValue(20),
    )), throwsFormatException);
    expect(() => parseTransferWorkbook(workbook(
      TextCellValue('00019'), TextCellValue('2026-12-14'), FormulaCellValue('10+10'),
    )), throwsFormatException);
  });
}
