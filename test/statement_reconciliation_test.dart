import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/statement_reconciliation.dart';

void main() {
  test('parses UTF-8 BOM, CRLF, quoted references and precise MRU', () {
    final rows = parseTransferStatement(
        '\uFEFFreference,date,amount\r\n"ab,cd",2026-12-14,123.40\r\n');
    expect(rows.single.reference, 'AB,CD');
    expect(rows.single.minor, 12340);
  });

  test('rejects invalid dates, malformed amounts and missing schema', () {
    for (final text in [
      'date,reference,amount\n2026-12-14,a,12',
      'reference,date,amount\na,2026-02-30,12',
      'reference,date,amount\na,2026-12-14,-12',
      'reference,date,amount\na,2026-12-14,12.001',
    ]) {
      expect(() => parseTransferStatement(text), throwsFormatException);
    }
  });

  test('requires provider, reference, date and amount; flags duplicate refs', () {
    final rows = [
      const StatementRow('A', '2026-12-14', 10000),
      const StatementRow('B', '2026-12-14', 10000),
      const StatementRow('C', '2026-12-14', 10000),
      const StatementRow('D', '2026-12-14', 10000),
      const StatementRow('D', '2026-12-15', 10000),
      const StatementRow('E', '2026-12-14', 10000),
    ];
    final ledger = [
      const RecordedTransfer('bankily', 'a', '2026-12-14', 10000),
      const RecordedTransfer('bankily', 'b', '2026-12-14', 10001),
      const RecordedTransfer('sedad', 'c', '2026-12-14', 10000),
      const RecordedTransfer('bankily', 'e', '2026-12-14', 10000),
      const RecordedTransfer('bankily', 'e', '2026-12-14', 10000),
    ];
    expect(matchTransferStatement('bankily', rows, ledger), [
      StatementMatch.exact, StatementMatch.conflict, StatementMatch.missing,
      StatementMatch.duplicate, StatementMatch.duplicate, StatementMatch.conflict,
    ]);
  });
}
