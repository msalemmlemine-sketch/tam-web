import 'package:flutter/material.dart';

import '../../services/representative_analysis.dart';

class InstitutionAnalysisScreen extends StatefulWidget {
  final RepresentativeAnalysis analysis;
  final String scope;
  final DateTime asOf;

  const InstitutionAnalysisScreen({
    super.key,
    required this.analysis,
    required this.scope,
    required this.asOf,
  });

  @override
  State<InstitutionAnalysisScreen> createState() =>
      _InstitutionAnalysisScreenState();
}

class _InstitutionAnalysisScreenState extends State<InstitutionAnalysisScreen> {
  bool _byCoverage = false;

  @override
  Widget build(BuildContext context) {
    final report = widget.analysis;
    final total = report.total;
    final rows = [...report.institutions];
    if (_byCoverage) {
      rows.sort((a, b) {
        if (a.name == null) return b.name == null ? 0 : 1;
        if (b.name == null) return -1;
        final rank = (b.coverage ?? -1).compareTo(a.coverage ?? -1);
        return rank != 0 ? rank : a.label.compareTo(b.label);
      });
    }
    final analysisDate = widget.asOf.toIso8601String().split('T').first;
    return Scaffold(
      appBar: AppBar(title: const Text('تحليل وضعية المؤسسات')),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: rows.length + 1,
        itemBuilder: (context, index) {
          if (index > 0) {
            final row = rows[index - 1];
            return Card(
                child: ListTile(
              title: Text(row.label),
              subtitle: Text('${row.members} منتسب • ${row.owing} عليهم متبقٍ\n'
                  'المستحق: ${row.due} • المدفوع: ${row.paid} • المتبقي: ${row.remaining} أوقية\n'
                  'نسبة التسديد: ${RepresentativeAnalysis.percent(row.coverage)}'),
            ));
          }
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.scope,
                    style: Theme.of(context).textTheme.titleLarge),
                Text(
                    'حتى $analysisDate • ${rows.length} مجموعات • ${total.members} منتسبًا'),
                const SizedBox(height: 8),
                Wrap(spacing: 12, runSpacing: 4, children: [
                  Text('المستحق: ${total.due} أوقية'),
                  Text('المدفوع: ${total.paid} أوقية'),
                  Text('المتبقي: ${total.remaining} أوقية'),
                  Text(
                      'نسبة التسديد: ${RepresentativeAnalysis.percent(total.coverage)}'),
                ]),
                const SizedBox(height: 12),
                Text('أين نتابع؟',
                    style: Theme.of(context).textTheme.titleMedium),
                for (final note in report.findings)
                  Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(note)),
                const SizedBox(height: 8),
                const Text(RepresentativeAnalysis.metricNote),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  ChoiceChip(
                      label: const Text('الأكثر مديونية'),
                      selected: !_byCoverage,
                      onSelected: (_) => setState(() => _byCoverage = false)),
                  ChoiceChip(
                      label: const Text('الأعلى تسديدًا'),
                      selected: _byCoverage,
                      onSelected: (_) => setState(() => _byCoverage = true)),
                ]),
              ]);
        },
      ),
    );
  }
}
