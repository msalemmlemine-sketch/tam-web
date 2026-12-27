import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../services/collection_report_service.dart';
import '../../services/collection_followup_service.dart';
import 'collection_followup_screen.dart';
import '../../services/export_service.dart';
import '../../services/payment_analysis.dart';
import '../../services/permission_service.dart';
import '../../services/dues_adjustment_service.dart';
import '../settings/dues_adjustment_screen.dart';

class CollectionAnalysisScreen extends StatefulWidget {
  const CollectionAnalysisScreen({super.key});
  @override
  State<CollectionAnalysisScreen> createState() =>
      _CollectionAnalysisScreenState();
}

class _CollectionAnalysisScreenState extends State<CollectionAnalysisScreen> {
  final _service = CollectionReportService();
  late DateTimeRange _range;
  late Future<CollectionAnalysis> _future;
  bool _exporting = false;
  bool _all = false;

  @override
  void initState() {
    super.initState();
    _range = _yearRange(
      DateTime.now().year < CollectionAnalysis.firstReportYear
          ? CollectionAnalysis.firstReportYear
          : DateTime.now().year,
    );
    _load();
  }

  void _load() {
    _future = _service.load(from: _range.start, through: _range.end);
  }

  DateTimeRange _yearRange(int year) {
    final today = DateTime.now();
    return DateTimeRange(
      start: DateTime(year),
      end: year == today.year ? today : DateTime(year, 12, 31),
    );
  }

  Future<void> _select() async {
    final year = _range.start.year;
    final now = _yearRange(year).end;
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: _range,
      firstDate: DateTime(year),
      lastDate: now,
      helpText: 'الفترة المالية من سنة $year فقط',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _range = picked;
      _all = false;
      _load();
    });
  }

  Future<void> _export() async {
    if (_exporting || !PermissionService.can(Permission.exportLists)) return;
    setState(() => _exporting = true);
    try {
      // Re-read before export so the file does not silently certify stale figures.
      final result = await _service.load(
        from: _range.start,
        through: _range.end,
      );
      if (!mounted) return;
      setState(() => _future = Future.value(result));
      await ExportService().exportCollectionReport(result);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تعذر إعداد التقرير. تحقق من الصلاحية والاتصال وحاول مجدداً.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _heading(String title, {String? subtitle}) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        if (subtitle != null)
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  Widget _metric(String label, String value, Color color) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _group(CollectionGroup g, {String? rank}) {
    final rate = g.collectionRate;
    return Card(
      margin: const EdgeInsets.only(bottom: 7),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (rank != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: CircleAvatar(
                      radius: 13,
                      child: Text(rank, style: const TextStyle(fontSize: 11)),
                    ),
                  ),
                Expanded(
                  child: Text(
                    g.label,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  CollectionAnalysis.rate(rate),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: rate != null && rate < 50
                        ? Colors.deepOrange.shade700
                        : Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
            if (rate != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: (rate / 100).clamp(0, 1).toDouble(),
                minHeight: 6,
                borderRadius: BorderRadius.circular(6),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'المستحق: ${g.due} · المسوّى: ${g.settled} · المتبقي: ${g.remaining} MRU',
            ),
            const SizedBox(height: 3),
            if (g.priorDebt != 0)
              Text(
                'ديون منذ 2026: ${g.cumulativeDebt} MRU',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            Text(
              'الاشتراكات المقبوضة خلال الفترة: ${g.subscription} MRU',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              'كامل: ${g.fullyPaid} · جزئي: ${g.partiallyPaid} · دون تسوية: ${g.unpaid} · ذوو الاستحقاق: ${g.eligible} · عمليات: ${g.receipts}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _groups(
    List<CollectionGroup> groups, {
    int? limit,
    bool ranks = false,
  }) {
    if (groups.isEmpty) return [const Text('لا توجد بيانات قابلة للمقارنة.')];
    final visible = limit == null ? groups : groups.take(limit).toList();
    return [
      for (var i = 0; i < visible.length; i++)
        _group(visible[i], rank: ranks ? '${i + 1}' : null),
    ];
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(
        title: Text('تحليل اشتراكات ${_range.start.year}'),
        actions: [
          if (CollectionFollowupService.canOpen)
            IconButton(tooltip:'متابعة التواصل مع المؤسسات',
              onPressed:_exporting?null:() async {
                await Navigator.of(context).push(MaterialPageRoute(builder:(_)=>const CollectionFollowupScreen()));
                if (mounted) setState(_load);
              }, icon:const Icon(Icons.contact_phone_outlined)),
          IconButton(
            tooltip: 'تحديث الأرقام',
            onPressed: _exporting ? null : () => setState(_load),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<CollectionAnalysis>(
        future: _future,
        builder: (ctx, snapshot) {
          if (snapshot.connectionState != ConnectionState.done)
            return const Center(child: CircularProgressIndicator());
          if (!snapshot.hasData || snapshot.hasError)
            return Center(
              child: TextButton(
                onPressed: () => setState(_load),
                child: const Text('تعذر قراءة البيانات. أعد المحاولة'),
              ),
            );
          final report = snapshot.data!, t = report.total;
          final colors = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              DropdownButtonFormField<int>(
                key: ValueKey(_range.start.year),
                value: _range.start.year,
                decoration: const InputDecoration(labelText: 'السنة المالية'),
                items: [
                  for (
                    var year = CollectionAnalysis.firstReportYear;
                    year <= DateTime.now().year;
                    year++
                  )
                    DropdownMenuItem(value: year, child: Text('$year')),
                ],
                onChanged: _exporting
                    ? null
                    : (year) {
                        if (year == null) return;
                        setState(() {
                          _range = _yearRange(year);
                          _all = false;
                          _load();
                        });
                      },
              ),
              OutlinedButton.icon(
                onPressed: _exporting ? null : _select,
                icon: const Icon(Icons.date_range),
                label: Text(report.period),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        report.source,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'الدفعات خلال الفترة؛ نسبة التسوية تراكمية حتى ${CollectionAnalysis.day(report.through)}.',
                      ),
                      if (report.pending > 0)
                        Text('عمليات محلية لم تزامن: ${report.pending}'),
                      if (!report.sealEligible)
                        const Text(
                          'التصدير دون الأختام الثلاثة إذا لم تتحقق شروط الاعتماد.',
                          style: TextStyle(color: Colors.deepOrange),
                        ),
                    ],
                  ),
                ),
              ),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: 1.8,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [
                  _metric(
                    'الاشتراكات المقبوضة (MRU)',
                    '${t.subscription}',
                    colors.primary,
                  ),
                  _metric('المستحق التراكمي', '${t.due}', colors.onSurface),
                  _metric(
                    'المسوّى من الاشتراكات',
                    '${t.settled}',
                    Colors.green.shade800,
                  ),
                  _metric(
                    t.priorDebt == 0 ? 'الرصيد المتبقي' : 'متبقي السنة',
                    '${t.remaining}',
                    Colors.deepOrange.shade700,
                  ),
                  _metric(
                    'نسبة التسوية',
                    CollectionAnalysis.rate(t.collectionRate),
                    colors.primary,
                  ),
                  if (t.priorDebt != 0)
                    _metric(
                      'ديون منذ 2026',
                      '${t.cumulativeDebt}',
                      Colors.deepOrange.shade700,
                    ),
                  if (t.priorDebt != 0)
                    _metric(
                      'ديون السنوات السابقة',
                      '${t.priorDebt}',
                      colors.onSurface,
                    ),
                  _metric(
                    'عدد عمليات الاشتراك',
                    '${t.receipts}',
                    colors.onSurface,
                  ),
                ],
              ),
              if (DuesAdjustmentService.canManage)
                OutlinedButton.icon(
                  onPressed: _exporting
                      ? null
                      : () async {
                          final changed = await Navigator.of(context)
                              .push<bool>(
                                MaterialPageRoute(
                                  builder: (_) => const MonthlyRateScreen(),
                                ),
                              );
                          if (changed == true && mounted) setState(_load);
                        },
                  icon: const Icon(Icons.edit_note),
                  label: const Text('تعديل مبلغ الاشتراك الشهري'),
                ),
              if (PermissionService.can(Permission.exportLists)) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _exporting ? null : _export,
                  icon: _exporting
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.picture_as_pdf_outlined),
                  label: Text(
                    _exporting ? 'يُعد الملف...' : 'توليد التقرير المكتوب PDF',
                  ),
                ),
              ],
              _heading('الملخص التنفيذي'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final line in report.findings)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            line,
                            style: const TextStyle(height: 1.6),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _heading(
                'التحصيل حسب المقاطعات',
                subtitle: 'يشمل المقاطعات دون دفعات',
              ),
              ..._groups(report.districts),
              _heading(
                'المؤسسات الأكثر التزاماً',
                subtitle: 'الترتيب حسب نسبة التسوية من المستحقات، لا الحجم',
              ),
              ..._groups(report.ranked, limit: 5, ranks: true),
              _heading(
                'المؤسسات الأدنى التزاماً',
                subtitle: 'أقل نسبة تسوية من المستحقات',
              ),
              ..._groups(
                report.ranked.reversed.toList(),
                limit: 5,
                ranks: true,
              ),
              _heading(
                'المؤسسات الأقل دفعاً',
                subtitle:
                    'قيمة اشتراكات الفترة للمؤسسات ذات الاستحقاق، تصاعدياً',
              ),
              ..._groups(report.leastCash, limit: 5, ranks: true),
              _heading(
                'أولوية متابعة الديون منذ 2026',
                subtitle: 'ترتيب حسب الرصيد التراكمي منذ 2026',
              ),
              ..._groups(report.debtPriority, limit: 5, ranks: true),
              _heading('الديون حسب سنة الاستحقاق منذ 2026'),
              for (final g in report.debtYears)
                ListTile(
                  title: Text(g.name),
                  subtitle: Text('المستحق ${g.due} · المسوّى ${g.settled}'),
                  trailing: Text(
                    '${g.remaining} MRU',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              _heading('التوزيع الشهري للاشتراكات'),
              if (report.months.isEmpty)
                const Text('لا توجد دفعات خلال الفترة.'),
              for (final g in report.months)
                ListTile(
                  title: Text(g.name),
                  subtitle: Text(
                    '${g.receipts} عملية · مستحق ${g.due} · مسوّى ${g.settled} · متبقٍ ${g.remaining}',
                  ),
                  trailing: Text(
                    '${g.subscription}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: () => setState(() => _all = !_all),
                icon: Icon(_all ? Icons.expand_less : Icons.expand_more),
                label: Text(
                  _all
                      ? 'إخفاء القائمة الكاملة'
                      : 'عرض جميع المؤسسات (${report.institutions.length})',
                ),
              ),
              if (_all) ..._groups(report.institutions),
              _heading('التوصيات الإجرائية'),
              for (var i = 0; i < report.recommendations.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text('${i + 1}. ${report.recommendations[i]}'),
                ),
              _heading('المنهجية وحدود التقرير'),
              Text(report.methodology, style: const TextStyle(height: 1.6)),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    ),
  );
}
