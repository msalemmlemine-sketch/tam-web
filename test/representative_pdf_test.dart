import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/screens/members/representative_overview_screen.dart';
import 'package:tam_mobile/services/representative_overview.dart';
import 'package:tam_mobile/services/representative_pdf.dart';

const first =
    RepresentativeMember('عضو تجريبي أول', 'ثانوية المثال', 1200, 700, 500, [
  RepresentativePayment(2026, '2026-12-03', 400),
  RepresentativePayment(2026, '2026-11-02', 300),
]);
const second =
    RepresentativeMember('عضو تجريبي ثان', 'ثانوية ثانية', 1200, 123, 1077, [
  RepresentativePayment(2026, null, 123),
]);
final snapshot = RepresentativeOverview(
    'مقاطعة تجريبية', 'district', DateTime(2026, 12, 8), 100, [first, second],
    collectionPhone: '22222222');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('exports scoped group and individual documents, rejecting foreign rows',
      () async {
    final group = await RepresentativePdf.build(snapshot);
    final individual = await RepresentativePdf.build(snapshot, member: first);
    expect(String.fromCharCodes(group.take(5)), '%PDF-');
    expect(String.fromCharCodes(individual.take(5)), '%PDF-');
    await expectLater(
      RepresentativePdf.build(snapshot,
          member: const RepresentativeMember('خارج النطاق', '', 0, 0, 0, [])),
      throwsArgumentError,
    );
    final dir = Platform.environment['TAM_EXPORT_QA'];
    if (dir != null) {
      await File('$dir/group.pdf').writeAsBytes(group);
      await File('$dir/individual.pdf').writeAsBytes(individual);
      final institution = RepresentativeOverview(
          'ثانوية المثال', 'institution', snapshot.asOf, 100, const [first],
          collectionPhone: '22222222');
      await File('$dir/institution.pdf')
          .writeAsBytes(await RepresentativePdf.build(institution));
      final long = RepresentativeOverview(
          snapshot.name,
          snapshot.scope,
          snapshot.asOf,
          100,
          List.generate(
              110,
              (i) => RepresentativeMember('عضو تجريبي $i', 'ثانوية المثال',
                  1200, 700, 500, first.payments)),
          collectionPhone: '22222222');
      await File('$dir/long.pdf')
          .writeAsBytes(await RepresentativePdf.build(long));
    }
  });

  test('missing destination does not produce a report without a header',
      () async {
    final noContact = RepresentativeOverview(
        'scope', 'district', snapshot.asOf, 100, const [first]);
    await expectLater(RepresentativePdf.build(noContact), throwsStateError);
  });

  test('individual selection rejects duplicates and changed records', () {
    expect(snapshot.matchForExport(first), same(first));
    final duplicate = RepresentativeOverview(
        snapshot.name, snapshot.scope, snapshot.asOf, 100, [first, first]);
    expect(duplicate.matchForExport(first), isNull);
    final changed = RepresentativeOverview(
        snapshot.name, snapshot.scope, snapshot.asOf, 100, [
      const RepresentativeMember(
          'عضو تجريبي أول', 'ثانوية المثال', 1200, 800, 400, [])
    ]);
    expect(changed.matchForExport(first), isNull);
  });

  testWidgets('cancel does not export and lost scope blocks download',
      (tester) async {
    var loads = 0;
    var deliveries = 0;
    await tester.pumpWidget(MaterialApp(
      home: RepresentativeOverviewScreen(
        load: () async => loads++ == 0 ? snapshot : null,
        deliver: (_, __) async {
          deliveries++;
        },
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كشف جماعي PDF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(loads, 1);
    await tester.tap(find.text(first.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كشف فردي PDF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مشاركة PDF'));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(deliveries, 0);
    expect(find.text('لم يعد هذا الكشف متاحًا. حدّث قائمة المنتسبين.'),
        findsOneWidget);
  });
}
