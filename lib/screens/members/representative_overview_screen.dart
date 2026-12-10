import 'package:flutter/material.dart';

import '../../services/representative_overview.dart';

class RepresentativeOverviewScreen extends StatefulWidget {
  const RepresentativeOverviewScreen({super.key});

  @override
  State<RepresentativeOverviewScreen> createState() =>
      _RepresentativeOverviewScreenState();
}

class _RepresentativeOverviewScreenState
    extends State<RepresentativeOverviewScreen> {
  final _service = RepresentativeOverviewService();
  late Future<RepresentativeOverview?> _future;

  @override
  void initState() {
    super.initState();
    _future = _service.load();
  }

  Future<void> _refresh() async {
    final request = _service.load();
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
                          ]),
                    );
                  final row = result.members[index - 1];
                  return Card(
                      child: ExpansionTile(
                    title: Text(row.name),
                    subtitle: Text(
                        '${result.scope == 'district' ? '${row.institution}\n' : ''}'
                        'المستحق: ${row.due} أوقية | المدفوع: ${row.paid} أوقية\nالمتبقي: ${row.remaining} أوقية'),
                    children: row.payments.isEmpty
                        ? const [ListTile(title: Text('لا توجد دفعات محتسبة.'))]
                        : row.payments
                            .map((p) => ListTile(
                                  title: Text('${p.amount} أوقية'),
                                  subtitle: Text(
                                      'سنة الاستحقاق ${p.year}${p.date == null ? '' : ' • تاريخ القبض ${p.date}'}'),
                                ))
                            .toList(),
                  ));
                },
              ),
            );
          },
        ),
      );
}
