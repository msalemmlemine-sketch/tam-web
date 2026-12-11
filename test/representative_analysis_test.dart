import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/screens/members/representative_overview_screen.dart';
import 'package:tam_mobile/services/representative_analysis.dart';
import 'package:tam_mobile/services/representative_overview.dart';
import 'package:tam_mobile/services/representative_summary_pdf.dart';

RepresentativeOverview snapshot(List<RepresentativeMember> members,
        {String scope = 'district'}) =>
    RepresentativeOverview(
        'النطاق التجريبي', scope, DateTime(2026, 12, 8), 100, members,
        collectionPhone: '22222222');

RepresentativeMember row(String school, int due, int paid, int remaining) =>
    RepresentativeMember('اسم فردي مستبعد', school, due, paid, remaining,
        const [RepresentativePayment(2026, '2026-11-30', 98765)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('aggregate separates paid from coverage and does not offset balances',
      () {
    final a = RepresentativeAnalysis.fromSnapshot(snapshot([
      row('ثانوية المثال', 100, 400, 0),
      row('ثانوية المثال', 100, 0, 100),
      row('ثانوية ثانية', 100, 80, 20),
      row('', 0, 0, 0),
    ]));
    expect(a.total.due, 300);
    expect(a.total.paid, 480);
    expect(a.total.remaining, 120);
    expect(a.total.coverage, .6);
    expect(a.institutions.first.remaining, 100);
    expect(a.institutions.first.coverage, .5);
    expect(a.findings.join(' '), contains('أدنى نسبة تسديد'));
    expect(a.findings.join(' '), contains('أعلى نسبة تسديد'));
    expect(a.findings.join(' '), contains('دون مؤسسة محددة'));
  });

  test('scope is limited and zero dues have no coverage or ranking', () {
    final a = RepresentativeAnalysis.fromSnapshot(snapshot([
      row('ثانوية المثال', 0, 99, 0),
      row('ثانوية ثانية', 0, 0, 0),
    ], scope: 'institution'));
    expect(a.institutions.single.label, 'النطاق التجريبي');
    expect(a.total.coverage, isNull);
    expect(a.findings.join(' '), isNot(contains('أعلى نسبة')));
  });

  test('peer anomaly identifies an actionable gap without causal inference',
      () {
    final a = RepresentativeAnalysis.fromSnapshot(snapshot([
      for (int i = 0; i < 5; i++)
        for (int j = 0; j < 3; j++)
          row('مؤسسة $i', 100, i == 0 ? 20 : 90, i == 0 ? 80 : 10),
    ]));
    expect(a.findings.join(' '), contains('فجوة تسديد ملحوظة'));
    expect(a.findings.join(' '), contains('قبل تفسير السبب'));
  });

  test('aggregate PDF generates independently from detailed renderer',
      () async {
    final s = snapshot([
      row('ثانوية المثال', 1100, 100, 1000),
      row('ثانوية ثانية', 1200, 900, 300)
    ]);
    final bytes = await RepresentativeSummaryPdf.build(
        analysis: RepresentativeAnalysis.fromSnapshot(s),
        asOf: s.asOf,
        scopeLabel: s.name,
        collectionPhone: s.collectionPhone);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    final dir = Platform.environment['TAM_EXPORT_QA'];
    if (dir != null) await File('$dir/totals.pdf').writeAsBytes(bytes);
  });

  testWidgets('summary and analysis are independent from detailed export',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: RepresentativeOverviewScreen(
      load: () async => snapshot([row('ثانوية المثال', 100, 0, 100)]),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كشف إجمالي PDF'));
    await tester.pumpAndSettle();
    expect(find.textContaining('دون أسماء المنتسبين'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحليل المؤسسات'));
    await tester.pumpAndSettle();
    expect(find.text('تحليل وضعية المؤسسات'), findsOneWidget);
    expect(find.text('اسم فردي مستبعد'), findsNothing);
    expect(find.text('الأكثر مديونية'), findsOneWidget);
  });
}
