import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/institution_rep_service.dart';

class InstitutionRepScreen extends StatefulWidget {
  const InstitutionRepScreen({super.key});
  @override
  State<InstitutionRepScreen> createState() => _InstitutionRepScreenState();
}

class _InstitutionRepScreenState extends State<InstitutionRepScreen>
    with WidgetsBindingObserver {
  final _service = InstitutionRepService();
  late Future<InstitutionRepSnapshot?> _future;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _future = _service.snapshot();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _refresh();
  }

  Future<void> _refresh() async {
    final next = _service.snapshot();
    setState(() => _future = next);
    try {
      await next;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('وضعية المؤسسة أو المقاطعة'),
      actions: [
        IconButton(
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
        ),
      ],
    ),
    body: FutureBuilder<InstitutionRepSnapshot?>(
      future: _future,
      builder: (context, snapshot) {
        // Never display old data while permission is being checked again.
        if (snapshot.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError)
          return Center(
            child: TextButton(
              onPressed: _refresh,
              child: const Text(
                'تعذر التحقق من الصلاحية أو تحميل البيانات. أعد المحاولة.',
              ),
            ),
          );
        final data = snapshot.data;
        if (data == null)
          return const Center(
            child: Text('لا توجد صلاحية ممثل مؤسسة أو مقاطعة لهذا الحساب.'),
          );
        final totalDue = data.members.fold<int>(0, (n, m) => n + m.ledger.due);
        final totalPaid = data.members.fold<int>(
          0,
          (n, m) => n + m.ledger.received,
        );
        final totalRemaining = data.members.fold<int>(
          0,
          (n, m) => n + m.ledger.remaining,
        );
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(14),
            children: [
              Text(
                '${data.scope == 'district' ? 'المقاطعة' : 'المؤسسة'}: ${data.institution}',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const Text('للاطلاع فقط • بيانات النطاق المحدد'),
              Text(
                'حتى ${data.asOf.toIso8601String().substring(0, 10)} • الاشتراك الشهري ${data.monthlyRate} أوقية',
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('عدد المنتسبين: ${data.members.length}'),
                      Text('المستحق: $totalDue أوقية'),
                      Text('اشتراكات مستلمة: $totalPaid أوقية'),
                      Text('المتبقي: $totalRemaining أوقية'),
                    ],
                  ),
                ),
              ),
              for (final m in data.members)
                Card(
                  child: ExpansionTile(
                    title: Text(m.name),
                    subtitle: Text(
                      '${data.scope == 'district' ? m.institutionName + '\n' : ''}المستحق ${m.ledger.due} | المدفوع ${m.ledger.received} | الدين ${m.ledger.remaining}',
                    ),
                    children: [
                      if (m.payments.isEmpty)
                        const ListTile(title: Text('لا توجد دفعات')),
                      for (final p in m.payments)
                        ListTile(
                          title: Text(
                            '${p.totalAmount} أوقية • سنة ${p.paymentYear}',
                          ),
                          subtitle: Text(
                            '${p.paymentDate ?? "تاريخ غير محدد"} | اشتراك ${p.subscriptionAmount} | بطاقة ${p.cardFee}${p.directToExecutive ? " | مباشر للتنفيذي" : ""}',
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
