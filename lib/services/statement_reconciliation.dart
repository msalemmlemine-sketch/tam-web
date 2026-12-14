import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart';

class StatementRow {
  const StatementRow(this.reference, this.date, this.minor);
  final String reference, date;
  final int minor;
}

class RecordedTransfer {
  const RecordedTransfer(this.provider, this.reference, this.date, this.minor);
  final String provider, reference, date;
  final int minor;
}

enum StatementMatch { exact, missing, conflict, duplicate }

String normalizeTransferReference(String reference) =>
    reference.trim().toUpperCase();

// Parse decimals without floating-point arithmetic. MRU supports 1/5 units;
// comparison at hundredths preserves imported data without rounding to MRU.
int? statementMinor(String input) {
  final match = RegExp(r'^([0-9]{1,10})(?:\.([0-9]{1,2}))?$')
      .firstMatch(input.trim());
  if (match == null) return null;
  final value = int.parse(match[1]!) * 100 +
      int.parse((match[2] ?? '').padRight(2, '0'));
  return value > 0 ? value : null;
}

bool _dateIsValid(String value) {
  final parsed = DateTime.tryParse(value);
  return RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(value) &&
      parsed != null &&
      parsed.year >= 2000 &&
      parsed.toIso8601String().startsWith(value);
}

List<StatementRow> parseTransferStatement(String input) {
  if (input.length > 500000) throw const FormatException('size');
  final clean = input.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n');
  final records = const CsvToListConverter(
    shouldParseNumbers: false,
    allowInvalid: false,
    eol: '\n',
  ).convert(clean);
  return _parseStatementRecords(records);
}

List<StatementRow> _parseStatementRecords(List<List<dynamic>> records) {
  if (records.isEmpty ||
      records.first.map((v) => v.toString().trim().toLowerCase()).join(',') !=
          'reference,date,amount') {
    throw const FormatException('header');
  }
  final rows = <StatementRow>[];
  for (final item in records.skip(1)) {
    if (item.every((v) => v.toString().trim().isEmpty)) continue;
    if (item.length != 3) throw const FormatException('row');
    final ref = normalizeTransferReference(item[0].toString());
    final date = item[1].toString().trim();
    final amount = statementMinor(item[2].toString());
    if (ref.isEmpty || ref.length > 128 || ref.contains(RegExp(r'[\x00-\x1f]')) ||
        !_dateIsValid(date) || amount == null || rows.length >= 2000) {
      throw const FormatException('row');
    }
    rows.add(StatementRow(ref, date, amount));
  }
  if (rows.isEmpty) throw const FormatException('empty');
  return List.unmodifiable(rows);
}

List<StatementMatch> matchTransferStatement(
  String provider,
  List<StatementRow> statement,
  Iterable<RecordedTransfer> ledger,
) {
  final multiplicity = <String, int>{};
  for (final row in statement) {
    multiplicity.update(row.reference, (n) => n + 1, ifAbsent: () => 1);
  }
  final index = <String, List<RecordedTransfer>>{};
  for (final row in ledger.where((row) => row.provider == provider)) {
    final ref = normalizeTransferReference(row.reference);
    (index[ref] ??= []).add(row);
  }
  return [
    for (final row in statement)
      if (multiplicity[row.reference]! > 1)
        StatementMatch.duplicate
      else if (index[row.reference] == null)
        StatementMatch.missing
      else if (index[row.reference]!.length == 1 &&
          index[row.reference]!.single.date == row.date &&
          index[row.reference]!.single.minor == row.minor)
        StatementMatch.exact
      else
        StatementMatch.conflict,
  ];
}

/// XLSX is a ZIP; bound metadata before handing the input to the decoder.
void _boundWorkbook(List<int> input) {
  if (input.length < 22 || input.length > 500000) {
    throw const FormatException('size');
  }
  final view = ByteData.sublistView(input is Uint8List ? input : Uint8List.fromList(input));
  int le(int at, int width) => width == 2
      ? view.getUint16(at, Endian.little)
      : view.getUint32(at, Endian.little);
  var end = input.length - 22;
  while (end >= 0 &&
      (le(end, 4) != 0x06054b50 || end + 22 + le(end + 20, 2) != input.length)) {
    end--;
  }
  if (end < 0 || le(end + 4, 2) != 0 || le(end + 6, 2) != 0) {
    throw const FormatException('archive');
  }
  final entries = le(end + 10, 2);
  final centralStart = le(end + 16, 4);
  if (entries == 0 || entries > 128 || le(end + 8, 2) != entries ||
      centralStart + le(end + 12, 4) != end) {
    throw const FormatException('archive');
  }
  var at = centralStart;
  var expanded = 0;
  for (var i = 0; i < entries; i++) {
    if (at + 46 > end || le(at, 4) != 0x02014b50 || (le(at + 8, 2) & 1) != 0) {
      throw const FormatException('archive');
    }
    expanded += le(at + 24, 4);
    if (expanded > 8000000) throw const FormatException('size');
    at += 46 + le(at + 28, 2) + le(at + 30, 2) + le(at + 32, 2);
  }
  if (at != end) throw const FormatException('archive');
}

List<StatementRow> parseTransferWorkbook(List<int> input) {
  _boundWorkbook(input);
  final sheets = Excel.decodeBytes(input).tables.values
      .where((sheet) => sheet.maxRows > 0).toList(growable: false);
  if (sheets.length != 1 || sheets.single.maxRows > 2001 ||
      sheets.single.maxColumns != 3) {
    throw const FormatException('sheets');
  }
  String dateLabel(int year, int month, int day) =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  String cell(CellValue? value, int col) {
    return switch (value) {
      null => '',
      TextCellValue() => value.value.toString(),
      DateCellValue() when col == 1 => dateLabel(value.year, value.month, value.day),
      DateTimeCellValue() when col == 1 => dateLabel(value.year, value.month, value.day),
      IntCellValue() when col == 2 => value.value.toString(),
      DoubleCellValue() when col == 2 &&
          value.value.isFinite && value.value.toString().length <= 14 => value.value.toString(),
      _ => throw const FormatException('cell'),
    };
  }
  return _parseStatementRecords([
    for (final row in sheets.single.rows)
      [for (var col = 0; col < 3; col++) cell(col < row.length ? row[col]?.value : null, col)],
  ]);
}
