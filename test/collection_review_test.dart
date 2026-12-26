import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/payment_analysis.dart';
import 'collection_review_fixture.dart';

void main() {
  test('43 institutions: exact names, tied zeros, partial and zero settlement, reconciled subtotals', () {
    final report=reviewFixture(), t=report.total;
    expect(report.institutions.length,43);
    expect(report.institutions.where((g)=>g.due>0).length,26);
    expect(report.institutions.where((g)=>g.due==0).length,17);
    expect(report.zeroCash.length,16);
    expect(report.lowestCashTies.length,16);
    expect(report.zeroCash.first.id,'i25');
    expect(report.zeroCash.first.due,3600);
    expect(report.institutions.singleWhere((g)=>g.id=='i0').name,'إ.  مؤسسة الاختبار 1');
    expect(t.eligible,28);
    expect(t.fullyPaid,5);
    expect(t.partiallyPaid,5);
    expect(t.unpaid,18);
    expect(t.fullyPaid+t.partiallyPaid+t.unpaid,t.eligible);
    expect(report.districts.fold<int>(0,(n,g)=>n+g.partiallyPaid),5);
    expect(report.districts.fold<int>(0,(n,g)=>n+g.unpaid),18);
    final due=CollectionGroup.subtotal('due',report.institutions.where((g)=>g.due>0));
    final none=CollectionGroup.subtotal('none',report.institutions.where((g)=>g.due==0));
    expect(due.due+none.due,t.due);
    expect(due.subscription+none.subscription,t.subscription);
    expect(report.findings.join(' '),contains('16 مؤسسة'));
    expect(report.findings.join(' '),contains('3600 أوقية جديدة'));
  });
}
