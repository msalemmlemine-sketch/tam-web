import '../../services/xlsx_report_export.dart';
import 'package:flutter/material.dart';
import '../members/member_name.dart';

import '../../models/district.dart';
import '../../models/institution.dart';
import '../../repositories/district_repository.dart';
import '../../repositories/institution_repository.dart';
import '../../services/export_service.dart';
import '../../services/report_service.dart';
import '../../models/app_role.dart';
import '../../services/permission_service.dart';

class MembersReportScreen extends StatefulWidget {
  const MembersReportScreen({super.key});

  @override
  State<MembersReportScreen> createState() => _MembersReportScreenState();
}

class _MembersReportScreenState extends State<MembersReportScreen> {
  final _reportService = ReportService();
  final _exportService = ExportService();

  final _institutionRepo = InstitutionRepository();

  final _districtRepo = DistrictRepository();

  List<Institution> _institutions = [];
  List<District> _districts = [];

  int? _institutionId;
  int? _districtId;

  late Future<List<MembersReportRow>> _future;

  @override
  void initState() {
    super.initState();

    _future = _reportService.membersReport();

    _loadFilters();
  }

  Future<void> _loadFilters() async {
    final institutions = await _institutionRepo.getAll();

    final districts = await _districtRepo.getAll();

    if (!mounted) return;

    setState(() {
      _institutions = institutions;
      _districts = districts;
    });
  }

  void _applyFilter({int? institutionId, int? districtId}) {
    setState(() {
      _institutionId = institutionId;

      _districtId = districtId;

      _future = _reportService.membersReport(
        institutionId: _institutionId,
        districtId: _districtId,
      );
    });
  }

  Future<void> _exportXlsx(List<MembersReportRow> rows) async {
    await const XlsxReportExport().share(
      fileName: 'تقرير_المنتسبين.xlsx',
      headers: [
        'الاسم',
        'المقاطعة',
        'المؤسسة',
        'الدليل المالي',
        'رقم البطاقة',
        'الهاتف',
        'الحالة',
      ],
      rows: rows
          .map(
            (r) => [
              r.member.name,
              r.districtName,
              r.institutionName,
              r.member.guide ?? '',
              r.member.cardNo ?? '',
              r.member.phone ?? '',
              r.member.membershipStatus,
            ],
          )
          .toList(),
    );
  }

  Future<void> _exportPdf(List<MembersReportRow> rows) async {
    final grouped =
        <({int district, int institution}), List<MembersReportRow>>{};
    for (final row in rows) {
      final key = (
        district: row.districtId,
        institution: row.member.institutionId,
      );
      (grouped[key] ??= []).add(row);
    }
    final groups = grouped.values.toList()
      ..sort((a, b) {
        final x = a.first, y = b.first;
        final order = x.districtSortOrder.compareTo(y.districtSortOrder);
        if (order != 0) return order;
        final name = x.districtName.compareTo(y.districtName);
        if (name != 0) return name;
        final institution = x.institutionName.compareTo(y.institutionName);
        return institution != 0
            ? institution
            : x.member.institutionId.compareTo(y.member.institutionId);
      });
    final sections = [
      for (final group in groups)
        ReportGroupedListSection(
          groupTitle:
              '${group.first.districtName} — ${group.first.institutionName}',
          rows: [
            for (final row in group)
              {
                'name': row.member.name,
                'guide': row.member.guide ?? '',
                'cardNo': row.member.cardNo ?? '',
                'phone': row.member.phone ?? '',
                'notes': row.member.membershipStatus,
              },
          ],
        ),
    ];

    await _exportService.exportPdfGroupedList(
      fileName: 'لائحة_المنتسبين.pdf',
      title: 'لائحة المنتسبين',
      groups: sections,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('تقرير المنتسبين'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(108),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int?>(
                  value: _districtId,
                  decoration: const InputDecoration(
                    labelText: 'تصفية حسب المقاطعة',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('كل المقاطعات'),
                    ),
                    ..._districts.map(
                      (d) => DropdownMenuItem(value: d.id, child: Text(d.name)),
                    ),
                  ],
                  onChanged: (v) => _applyFilter(districtId: v),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<int?>(
                  key: ValueKey(_districtId),
                  value: _institutionId,
                  decoration: const InputDecoration(
                    labelText: 'تصفية حسب المؤسسة',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('كل المؤسسات'),
                    ),
                    ..._institutions
                        .where(
                          (i) =>
                              _districtId == null ||
                              i.districtId == _districtId,
                        )
                        .map(
                          (i) => DropdownMenuItem(
                            value: i.id,
                            child: Text(i.name),
                          ),
                        ),
                  ],
                  onChanged: (v) =>
                      _applyFilter(institutionId: v, districtId: _districtId),
                ),
              ],
            ),
          ),
        ),
      ),
      body: FutureBuilder<List<MembersReportRow>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => _applyFilter(
                  institutionId: _institutionId,
                  districtId: _districtId,
                ),
                child: const Text('تعذّر تحميل التقرير. أعد المحاولة'),
              ),
            );
          }
          if (snapshot.connectionState != ConnectionState.done ||
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final rows = snapshot.data!;
          if (rows.isEmpty) {
            return const Center(child: Text('لا يوجد منتسبون ضمن هذه التصفية'));
          }

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('${rows.length} منتسب'),
                    Row(
                      children: [
                        if (PermissionService.can(Permission.exportLists))
                          IconButton(
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            onPressed: () => _exportPdf(rows),
                            tooltip: 'تصدير PDF',
                          ),
                        if (PermissionService.can(Permission.exportLists))
                          IconButton(
                            icon: const Icon(Icons.table_chart_outlined),
                            onPressed: () => _exportXlsx(rows),
                            tooltip: 'تصدير Excel (.xlsx)',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final r = rows[index];

                    return MemberNameTile(
                      name: r.member.name,
                      subtitle: Text(
                        '${r.districtName} — '
                        '${r.institutionName}',
                      ),
                      trailing: Text(r.member.phone ?? ''),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
