import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';

import '../models/app_role.dart';
import 'file_delivery.dart';
import 'permission_service.dart';

class XlsxReportExport {
  const XlsxReportExport();

  Uint8List build({
    required List<String> headers,
    required List<List<String>> rows,
    List<String>? totalsRow,
    Set<int> numericColumns = const {},
    int? rightmostColumn,
  }) {
    final columnOrder = [
      if (rightmostColumn != null) rightmostColumn,
      for (var i = 0; i < headers.length; i++)
        if (i != rightmostColumn) i,
    ];
    if (headers.isEmpty ||
        columnOrder.any((i) => i < 0 || i >= headers.length) ||
        rows.any((r) => r.length != headers.length) ||
        (totalsRow != null && totalsRow.length != headers.length)) {
      throw ArgumentError('Inconsistent report columns');
    }
    final book = Excel.createExcel();
    final name = book.getDefaultSheet()!;
    book.rename(name, 'التقرير');
    book.setDefaultSheet('التقرير');
    final sheet = book['التقرير']..isRTL = true;
    sheet.appendRow(columnOrder.map((i) => TextCellValue(headers[i])).toList());
    final heading = CellStyle(
      bold: true,
      backgroundColorHex: ExcelColor.fromHexString('#D1E8DF'),
      horizontalAlign: HorizontalAlign.Right,
    );
    List<CellValue?> data(List<String> row) => [
          for (final i in columnOrder)
            if (row[i].isEmpty)
              null
            else if (numericColumns.contains(i) && int.tryParse(row[i]) != null)
              IntCellValue(int.parse(row[i]))
            else if (numericColumns.contains(i) &&
                double.tryParse(row[i])?.isFinite == true)
              DoubleCellValue(double.parse(row[i]))
            else
              TextCellValue(row[i]),
        ];
    for (final row in rows) {
      sheet.appendRow(data(row));
    }
    if (totalsRow != null) sheet.appendRow(data(totalsRow));
    for (var i = 0; i < columnOrder.length; i++) {
      sheet.setColumnWidth(i, i == 0 ? 30 : 21);
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0))
          .cellStyle = heading;
      if (totalsRow != null) {
        sheet
            .cell(CellIndex.indexByColumnRow(
                columnIndex: i, rowIndex: rows.length + 1))
            .cellStyle = CellStyle(bold: true);
      }
    }
    // excel 4.0.6 can lose the view setting after renaming the default
    // sheet. Normalize the single generated worksheet's view, never data.
    final encoded = ZipDecoder().decodeBytes(book.encode()!);
    final patched = Archive();
    for (final file in encoded.files) {
      if (!file.name.startsWith('xl/worksheets/sheet') ||
          !file.name.endsWith('.xml')) {
        patched.addFile(file);
        continue;
      }
      var xml = utf8.decode(file.content as List<int>);
      if (!xml.contains('rightToLeft=')) {
        xml = xml.replaceFirst('<sheetView ', '<sheetView rightToLeft="1" ');
      }
      final bytes = utf8.encode(xml);
      patched.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    return Uint8List.fromList(ZipEncoder().encode(patched)!);
  }

  Future<void> share({
    required String fileName,
    required List<String> headers,
    required List<List<String>> rows,
    List<String>? totalsRow,
    Set<int> numericColumns = const {},
    int? rightmostColumn,
  }) async {
    PermissionService.require(Permission.exportLists);
    final bytes = build(
        headers: headers,
        rows: rows,
        totalsRow: totalsRow,
        numericColumns: numericColumns,
        rightmostColumn: rightmostColumn);
    PermissionService.require(Permission.exportLists);
    await deliverFile(fileName, bytes);
  }
}
