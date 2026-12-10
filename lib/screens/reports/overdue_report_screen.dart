import '../../services/xlsx_report_export.dart';
import 'package:flutter/material.dart';
import '../members/member_name.dart';

import '../../models/app_role.dart';
import '../../models/district.dart';
import '../../repositories/district_repository.dart';
import '../../services/export_service.dart';
import '../../services/permission_service.dart';
import '../../services/report_service.dart';

class OverdueReportScreen extends StatefulWidget {
  const OverdueReportScreen({super.key});

  @override
  State<OverdueReportScreen> createState() => _OverdueReportScreenState();
}

class _OverdueReportScreenState extends State<OverdueReportScreen> {
  final _reportService = ReportService();
  final _exportService = ExportService();
  late Future<List<MemberDebtRow>> _future;
  late final Future<List<District>> _districts;
  DateTime _asOf = DateTime.now();
  int? _districtId;

  String get _date => _asOf.toIso8601String().substring(0, 10);

  static const _headers = [
    'الاسم',
    'المقاطعة',
    'المؤسسة',
    'المستحق',
    'المسدّد من المستحق',
    'المتبقي',
    'دفعات الاشتراك المستلمة',
    'غير المخصص',
  ];

  @override
  void initState() {
    super.initState();
    _load();
    _districts = DistrictRepository().getAll();
  }

  void _load() {
    _future = _reportService.overdueReport(
      referenceDate: _asOf,
      districtId: _districtId,
    );
  }

  List<List<String>> _table(List<MemberDebtRow> rows) => [
        for (final r in rows)
          [
            r.member.name,
            r.districtName,
            r.institutionName,
            r.totalDue.toStringAsFixed(0),
            r.totalPaid.toStringAsFixed(0),
            r.remaining.toStringAsFixed(0),
            '${r.received}',
            '${r.unallocated}',
          ],
      ];

  List<String> _totals(List<MemberDebtRow> rows) => [
        'الإجمالي',
        '',
        '',
        rows.fold<double>(0, (t, r) => t + r.totalDue).toStringAsFixed(0),
        rows.fold<double>(0, (t, r) => t + r.totalPaid).toStringAsFixed(0),
        rows.fold<double>(0, (t, r) => t + r.remaining).toStringAsFixed(0),
        '${rows.fold<int>(0, (t, r) => t + r.received)}',
        '${rows.fold<int>(0, (t, r) => t + r.unallocated)}',
      ];

  Future<void> _export(List<MemberDebtRow> rows, {required bool pdf}) async {
    if (!PermissionService.can(Permission.exportLists)) return;
    try {
      if (pdf) {
        await _exportService.exportPdfTable(
          fileName: 'تقرير_المتأخرات_$_date.pdf',
          title: 'تقرير المتأخرات حتى $_date',
          headers: _headers,
          rows: _table(rows),
          totalsRow: _totals(rows),
        );
      } else {
        await const XlsxReportExport().share(
          numericColumns: const {3, 4, 5, 6, 7},
          fileName: 'تقرير_المتأخرات_$_date.xlsx',
          headers: _headers,
          rows: _table(rows),
          totalsRow: _totals(rows),
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تعذّر تصدير التقرير')));
    }
  }

  Future<void> _chooseDate() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _asOf,
      firstDate:
          now.isBefore(DateTime(2026)) ? DateTime(now.year) : DateTime(2026),
      lastDate: now,
    );
    if (selected == null || !mounted) return;
    setState(() {
      _asOf = selected;
      _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تقرير المتأخرات')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OutlinedButton.icon(
                  onPressed: _chooseDate,
                  icon: const Icon(Icons.calendar_today),
                  label: Text('حتى تاريخ $_date'),
                ),
                FutureBuilder<List<District>>(
                  future: _districts,
                  builder: (_, snapshot) => DropdownButtonFormField<int>(
                    value: _districtId,
                    decoration: const InputDecoration(labelText: 'المقاطعة'),
                    items: [
                      const DropdownMenuItem<int>(child: Text('كل المقاطعات')),
                      for (final d in snapshot.data ?? const <District>[])
                        DropdownMenuItem<int>(value: d.id, child: Text(d.name)),
                    ],
                    onChanged: (id) => setState(() {
                      _districtId = id;
                      _load();
                    }),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<MemberDebtRow>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(_load),
                      child: const Text('تعذّر تحميل المتأخرات. أعد المحاولة'),
                    ),
                  );
                }
                if (snapshot.connectionState != ConnectionState.done ||
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final rows = snapshot.data!;
                if (rows.isEmpty) {
                  return const Center(
                    child: Text('لا توجد متأخرات ضمن هذه التصفية'),
                  );
                }
                final remaining = rows.fold<double>(
                  0,
                  (s, r) => s + r.remaining,
                );
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${rows.length} منتسب — المتبقي ${remaining.toStringAsFixed(0)} أوقية',
                            ),
                          ),
                          if (PermissionService.can(
                            Permission.exportLists,
                          )) ...[
                            IconButton(
                              icon: const Icon(Icons.picture_as_pdf_outlined),
                              onPressed: () => _export(rows, pdf: true),
                              tooltip: 'تصدير PDF',
                            ),
                            IconButton(
                              icon: const Icon(Icons.table_chart_outlined),
                              onPressed: () => _export(rows, pdf: false),
                              tooltip: 'تصدير Excel (.xlsx)',
                            ),
                          ],
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, index) {
                          final r = rows[index];
                          return MemberNameTile(
                            name: r.member.name,
                            subtitle: Text(
                              '${r.districtName} — ${r.institutionName}',
                            ),
                            trailing: Text(
                              '${r.remaining.toStringAsFixed(0)} أوقية',
                              style: TextStyle(
                                color: Colors.red.shade700,
                                fontWeight: FontWeight.bold,
                              ),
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
}
