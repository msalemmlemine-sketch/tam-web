import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../services/file_delivery.dart';
import '../../services/representative_overview.dart';
import '../../services/representative_pdf.dart';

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
  }) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final plural = member == null;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(plural ? 'كشف جماعي' : 'كشف فردي'),
          content: Text(plural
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

      final bytes = await RepresentativePdf.build(fresh, member: selected);
      if (!mounted) return;
      final filename = plural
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
                            OutlinedButton.icon(
                              onPressed: _exporting || result.members.isEmpty
                                  ? null
                                  : () => _export(result),
                              icon: const Icon(Icons.picture_as_pdf_outlined),
                              label: const Text('كشف جماعي PDF'),
                            ),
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
