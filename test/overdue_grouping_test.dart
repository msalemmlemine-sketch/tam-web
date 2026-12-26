import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/services/report_service.dart';
import 'package:tam_mobile/services/overdue_grouping.dart';

MemberDebtRow overdueFixture(int id,int district,int institution,double balance,{String? name}) => MemberDebtRow(
  member: Member(id:id,districtId:district,institutionId:institution,name:name??'منتسب تجريبي $id',
    createdAt:'2026-01-01',updatedAt:'2026-01-01'),
  districtName: district==1?'المقاطعة الأولى':'المقاطعة الثانية',
  institutionName:'إ.  مؤسسة اختبار',
  totalDue:1000,totalPaid:1000-balance,remaining:balance,
);

List<MemberDebtRow> overdueFixtures()=>[
  overdueFixture(1,1,10,100),
  overdueFixture(2,1,10,300),
  overdueFixture(3,1,11,200),
  overdueFixture(4,2,12,500),
  overdueFixture(5,2,12,0),
];

void main(){
  test('groups by database IDs, preserves names and reconciles every subtotal',(){
    final report=GroupedOverdueReport.fromRows(overdueFixtures(),DateTime(2026,12,26));
    expect(report.districts.length,2);
    expect(report.institutions.length,3);
    expect(report.districts.first.institutions.first.name,'إ.  مؤسسة اختبار');
    expect(report.districts.first.institutions.first.rows.map((r)=>r.member.id),[2,1]);
    expect(report.districts.first.institutions.first.totals.remaining,400);
    expect(report.districts.first.totals.remaining,600);
    expect(report.totals.count,4);
    expect(report.totals.due,4000);
    expect(report.totals.settled,2900);
    expect(report.totals.remaining,1100);
    expect(report.detailRows.length,4);
    expect(report.detailTotal[5],'1100');
  });
  test('rejects duplicate ledger entries',(){
    final rows=overdueFixtures();
    expect(()=>GroupedOverdueReport.fromRows([...rows,rows.first],DateTime(2026)),throwsStateError);
  });
}
