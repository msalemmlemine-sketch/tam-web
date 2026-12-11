import 'package:flutter/material.dart';
import '../members/member_name.dart';

import '../../models/app_role.dart';
import '../../models/payment_method.dart';
import '../../services/export_service.dart';
import '../../widgets/payment_receipt_button.dart';
import '../../services/permission_service.dart';
import '../../services/report_service.dart';
import '../../services/subscription_ledger.dart';

class PaymentsReportScreen extends StatefulWidget {
  const PaymentsReportScreen({super.key});

  @override
  State<PaymentsReportScreen> createState() => _PaymentsReportScreenState();
}

class _PaymentsReportScreenState extends State<PaymentsReportScreen> {
  final _service = ReportService();
  final _exportService = ExportService();
  late DateTimeRange _range;
  late Future<List<PaymentReportRow>> _future;
  String? _method;
  String? _district;
  bool _exporting = false;

  static const _headers = [
    'التاريخ',
    'المنتسب',
    'المقاطعة',
    'المؤسسة',
    'طريقة الدفع',
    'المرجع',
    'الاشتراك',
    'البطاقة',
    'الإجمالي',
  ];

  static String _date(DateTime value) =>
      value.toIso8601String().substring(0, 10);
  String get _rangeLabel => '${_date(_range.start)} إلى ${_date(_range.end)}';

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _range = DateTimeRange(start: DateTime(now.year, now.month), end: now);
    _load();
  }

  void _load() => _future = _service.paymentsReport(
        from: _range.start,
        through: _range.end,
      );

  Future<void> _chooseRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      initialDateRange: _range,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (range == null || !mounted) return;
    setState(() {
      _range = range;
      _district = null;
      _load();
    });
  }

  String _paymentDate(PaymentReportRow row) {
    final recorded = row.recordedDate;
    return recorded == null ? 'غير مسجل' : _date(recorded);
  }

  List<String> _toRow(PaymentReportRow row) => [
        _paymentDate(row),
        row.memberName,
        row.districtName,
        row.institutionName,
        PaymentMethod.labelOf(row.payment.paymentMethod),
        row.payment.paymentReference ?? '',
        '${ledgerUnits(row.payment.subscriptionAmount)}',
        '${ledgerUnits(row.payment.cardFee)}',
        '${ledgerUnits(row.payment.totalAmount)}',
      ];

  List<String> _totals(List<PaymentReportRow> rows) => [
        '',
        'الإجمالي',
        '',
        '',
        '',
        '',
        '${rows.fold<int>(0, (sum, row) => sum + ledgerUnits(row.payment.subscriptionAmount))}',
        '${rows.fold<int>(0, (sum, row) => sum + ledgerUnits(row.payment.cardFee))}',
        '${rows.fold<int>(0, (sum, row) => sum + ledgerUnits(row.payment.totalAmount))}',
      ];

  String _spreadsheetText(String value) =>
      RegExp(r'^[=+@\-\t\r\n]').hasMatch(value.trimLeft()) ||
              RegExp(r'^[\t\r\n]').hasMatch(value)
          ? "'$value"
          : value;

  Future<void> _export(List<PaymentReportRow> rows, {required bool pdf}) async {
    if (_exporting || !PermissionService.can(Permission.exportLists)) return;
    setState(() => _exporting = true);
    final name = 'كشف_الدفعات_${_date(_range.start)}_${_date(_range.end)}';
    final table = rows.map(_toRow).toList();
    final totals = _totals(rows);
    try {
      if (pdf) {
        await _exportService.exportPdfTable(
          includeCollectionHeader: true,
          fileName: '$name.pdf',
          title: 'كشف الدفعات: $_rangeLabel',
          headers: _headers,
          rows: table,
          totalsRow: totals,
          rightmostColumn: 1, // اسم المنتسب
        );
      } else {
        await _exportService.exportCsv(
          fileName: '$name.csv',
          headers: _headers,
          rows: [
            for (final row in table)
              [
                for (var column = 0; column < row.length; column++)
                  if (column >= 1 && column <= 5)
                    _spreadsheetText(row[column])
                  else
                    row[column],
              ],
          ],
          totalsRow: totals,
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تعذّر تصدير الكشف')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('كشف الدفعات'),
          actions: [
            IconButton(
              tooltip: 'تحديث',
              onPressed: () => setState(_load),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: Column(
          children: [
            OutlinedButton.icon(
              onPressed: _chooseRange,
              icon: const Icon(Icons.date_range),
              label: Text(_rangeLabel),
            ),
            Expanded(
              child: FutureBuilder<List<PaymentReportRow>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: () => setState(_load),
                        child:
                            const Text('تعذّر تحميل كشف الدفعات. أعد المحاولة'),
                      ),
                    );
                  }
                  if (snapshot.connectionState != ConnectionState.done ||
                      !snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final source = snapshot.data!;
                  final districts = source
                      .map((r) => r.districtName)
                      .toSet()
                      .toList()
                    ..sort();
                  final methods = source
                      .map((r) => r.payment.paymentMethod)
                      .toSet()
                      .toList()
                    ..sort();
                  final district =
                      districts.contains(_district) ? _district : null;
                  final method = methods.contains(_method) ? _method : null;
                  final rows = source
                      .where(
                        (row) =>
                            (district == null ||
                                row.districtName == district) &&
                            (method == null ||
                                row.payment.paymentMethod == method),
                      )
                      .toList();
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                key: ValueKey((district, districts.join('|'))),
                                value: district,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'المقاطعة',
                                ),
                                items: [
                                  const DropdownMenuItem<String>(
                                    child: Text('كل المقاطعات'),
                                  ),
                                  for (final d in districts)
                                    DropdownMenuItem(value: d, child: Text(d)),
                                ],
                                onChanged: (value) =>
                                    setState(() => _district = value),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                key: ValueKey((method, methods.join('|'))),
                                value: method,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'طريقة الدفع',
                                ),
                                items: [
                                  const DropdownMenuItem<String>(
                                    child: Text('كل الطرق'),
                                  ),
                                  for (final m in methods)
                                    DropdownMenuItem(
                                      value: m,
                                      child: Text(PaymentMethod.labelOf(m)),
                                    ),
                                ],
                                onChanged: (value) =>
                                    setState(() => _method = value),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${rows.length} دفعة — ${_totals(rows).last} أوقية',
                              ),
                            ),
                            if (PermissionService.can(
                                Permission.exportLists)) ...[
                              IconButton(
                                tooltip: 'تصدير PDF',
                                onPressed: rows.isEmpty || _exporting
                                    ? null
                                    : () => _export(rows, pdf: true),
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                              ),
                              IconButton(
                                tooltip: 'تصدير CSV',
                                onPressed: rows.isEmpty || _exporting
                                    ? null
                                    : () => _export(rows, pdf: false),
                                icon: const Icon(Icons.table_chart_outlined),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Expanded(
                        child: rows.isEmpty
                            ? const Center(
                                child: Text('لا توجد دفعات ضمن هذه التصفية'),
                              )
                            : ListView.builder(
                                itemCount: rows.length,
                                itemBuilder: (_, index) {
                                  final row = rows[index];
                                  final p = row.payment;
                                  return MemberNameTile(
                                    name: row.memberName,
                                    subtitle: Text(
                                      '${_paymentDate(row)} • ${row.districtName} • '
                                      '${PaymentMethod.labelOf(p.paymentMethod)}'
                                      '${p.paymentReference?.isNotEmpty == true ? ' • ${p.paymentReference}' : ''}',
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                            '${ledgerUnits(p.totalAmount)} أوقية'),
                                        PaymentReceiptButton(paymentId: p.id),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      );
}
