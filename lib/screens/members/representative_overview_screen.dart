import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../services/file_delivery.dart';
import '../../services/export_service.dart';
import '../../services/institution_rep_service.dart';
import '../../services/payment_analysis.dart';
import '../../services/representative_analysis.dart';
import '../../services/representative_overview.dart';
import '../../services/representative_pdf.dart';
import '../../services/representative_summary_pdf.dart';
import 'institution_analysis_screen.dart';

class RepresentativeOverviewScreen extends StatefulWidget {
  const RepresentativeOverviewScreen({super.key, this.load, this.deliver});

  final Future<RepresentativeOverview?> Function()? load;
  final Future<void> Function(String fileName, List<int> bytes)? deliver;

  @override
  State<RepresentativeOverviewScreen> createState() =>
      _RepresentativeOverviewScreenState();
}

class _RepresentativeOverviewScreenState
    extends State<RepresentativeOverviewScreen> {
  final _service = RepresentativeOverviewService();
  late Future<RepresentativeOverview?> _future;
  bool _exporting = false;

  Future<RepresentativeOverview?> _load() =>
      widget.load?.call() ?? _service.load();

  Future<void> _export(
    RepresentativeOverview shown, {
    RepresentativeMember? member,
    bool aggregate = false,
  }) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final plural = member == null;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(aggregate
              ? 'كشف إجمالي'
              : plural
                  ? 'كشف جماعي'
                  : 'كشف فردي'),
          content: Text(aggregate
              ? 'سيضم الملف الأرقام الإجمالية حسب المؤسسة دون أسماء المنتسبين أو تفاصيل دفعاتهم.'
              : plural
                  ? 'سيضم الملف أسماء المنتسبين ودفعاتهم والمتبقي في ${shown.name}. شاركه فقط مع الجهة المخوّلة.'
                  : 'سيضم الملف دفعات ${member.name} والمتبقي. شاركه على الخاص مع المنتسب أو الجهة المخوّلة.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text(kIsWeb ? 'تنزيل PDF' : 'مشاركة PDF'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      // Reauthorize with the server, and export only data returned by that
      // request. Do not export from an old screen or a changed assignment.
      final fresh = await _load();
      if (!mounted) return;
      if (fresh == null ||
          fresh.name != shown.name ||
          fresh.scope != shown.scope) {
        _notice('لم يعد هذا الكشف متاحًا. حدّث قائمة المنتسبين.');
        return;
      }
      final selected = member == null || shown.matchForExport(member) == null
          ? null
          : fresh.matchForExport(member);
      if (member != null && selected == null) {
        _notice(
            'تعذّر تحديد المنتسب بعد التحديث. حدّث القائمة ثم أعد الاختيار.');
        return;
      }
      if (fresh.members.isEmpty) {
        _notice('لا يوجد منتسبون لتصدير كشفهم.');
        return;
      }

      final bytes = aggregate
          ? await RepresentativeSummaryPdf.build(
              analysis: RepresentativeAnalysis.fromSnapshot(fresh),
              asOf: fresh.asOf,
              scopeLabel: fresh.name,
              collectionPhone: fresh.collectionPhone)
          : await RepresentativePdf.build(fresh, member: selected);
      if (!mounted) return;
      final filename = aggregate
          ? 'tam-institution-totals.pdf'
          : plural
              ? 'tam-group-subscriptions.pdf'
              : 'tam-member-subscription.pdf';
      await (widget.deliver ?? deliverFile)(filename, bytes);
    } catch (_) {
      if (mounted) {
        _notice('تعذّر إعداد ملف PDF. تحقق من الاتصال وحاول مجددًا.');
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _districtPdf(RepresentativeOverview shown) async {
    if (_exporting || shown.scope != 'district') return;
    final now = shown.asOf.year;
    final year = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('سنة تقرير المقاطعة'),
        children: [
          for (var y = now; y >= CollectionAnalysis.firstReportYear; y--)
            SimpleDialogOption(onPressed: () => Navigator.pop(context, y), child: Text('$y')),
        ],
      ),
    );
    if (year == null || !mounted) return;
    setState(() => _exporting = true);
    try {
      final scoped = await InstitutionRepService().districtCollection(year);
      if (!mounted) return;
      if (scoped == null || scoped.district != shown.name) {
        _notice('تغيّر نطاق المقاطعة أو لم تعد مخولًا.');
        return;
      }
      final bytes = await ExportService().buildDistrictCollectionReport(scoped);
      if (!mounted || !InstitutionRepService.canUseSnapshot(scoped.accountId)) return;
      await (widget.deliver ?? deliverFile)('تقرير_اشتراكات_المقاطعة_$year.pdf', bytes);
    } catch (_) {
      if (mounted) _notice('تعذر إعداد التقرير. تحقق من الاتصال والصلاحية.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _notice(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<void> _refresh() async {
    final request = _load();
    setState(() => _future = request);
    try {
      await request;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('وضعية المنتسبين'), actions: [
          IconButton(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث'),
        ]),
        body: FutureBuilder<RepresentativeOverview?>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return const Center(
                  child: Text(
                      'تعذّر تحميل وضعية المنتسبين. تحقق من الاتصال ثم حدّث الصفحة.'));
            }
            final result = snapshot.data;
            if (result == null)
              return const Center(
                  child: Text('هذا العرض غير متاح للحساب الحالي.'));
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                itemCount: result.members.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0)
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(result.name,
                                style: Theme.of(context).textTheme.titleLarge),
                            Text(
                                '${result.members.length} منتسب • عرض للقراءة فقط'),
                            Text(
                                'الاشتراكات منذ 2026 حسب التعرفة الشهرية المتاحة (${result.monthlyRate} أوقية).'),
                            const Text(
                                'دفعات ما قبل 2026 ليست ضمن هذه الحسابات.'),
                            const SizedBox(height: 8),
                            Wrap(spacing: 8, runSpacing: 6, children: [
                              if (result.scope == 'district')
                                FilledButton.icon(
                                  onPressed: _exporting ? null : () => _districtPdf(result),
                                  icon: const Icon(Icons.picture_as_pdf_outlined),
                                  label: const Text('تقرير اشتراكات المقاطعة PDF'),
                                ),
                              OutlinedButton.icon(
                                onPressed: _exporting || result.members.isEmpty
                                    ? null
                                    : () => _export(result),
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                                label: const Text('كشف جماعي PDF'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _exporting || result.members.isEmpty
                                    ? null
                                    : () => _export(result, aggregate: true),
                                icon: const Icon(Icons.summarize_outlined),
                                label: const Text('كشف إجمالي PDF'),
                              ),
                              OutlinedButton.icon(
                                onPressed: result.members.isEmpty
                                    ? null
                                    : () {
                                        final report =
                                            RepresentativeAnalysis.fromSnapshot(
                                                result);
                                        Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                                builder: (_) =>
                                                    InstitutionAnalysisScreen(
                                                        analysis: report,
                                                        scope: result.name,
                                                        asOf: result.asOf)));
                                      },
                                icon: const Icon(Icons.analytics_outlined),
                                label: const Text('تحليل المؤسسات'),
                              ),
                            ]),
                          ]),
                    );
                  final row = result.members[index - 1];
                  return Card(
                      child: ExpansionTile(
                    title: Text(row.name),
                    subtitle: Text(
                        '${result.scope == 'district' ? '${row.institution}\n' : ''}'
                        'المستحق: ${row.due} أوقية | المدفوع: ${row.paid} أوقية\nالمتبقي: ${row.remaining} أوقية'),
                    children: [
                      ListTile(
                        enabled: !_exporting,
                        leading: const Icon(Icons.picture_as_pdf_outlined),
                        title: const Text('كشف فردي PDF'),
                        onTap: _exporting
                            ? null
                            : () => _export(result, member: row),
                      ),
                      if (row.payments.isEmpty)
                        const ListTile(title: Text('لا توجد دفعات محتسبة.')),
                      ...row.payments.map((p) => ListTile(
                            title: Text('${p.amount} أوقية'),
                            subtitle: Text(
                                'سنة الاستحقاق ${p.year}${p.date == null ? '' : ' • تاريخ القبض ${p.date}'}'),
                          )),
                    ],
                  ));
                },
              ),
            );
          },
        ),
      );
}
