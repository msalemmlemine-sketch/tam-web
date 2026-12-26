import 'report_service.dart';

/// A view of the existing ledger rows. Never changes the underlying debts.
class OverdueTotals {
  final int count;
  final double due, settled, remaining;
  final int received, unallocated;
  const OverdueTotals(this.count, this.due, this.settled, this.remaining,
      this.received, this.unallocated);

  factory OverdueTotals.fromRows(Iterable<MemberDebtRow> rows) {
    var count=0, received=0, unallocated=0;
    double due=0, settled=0, remaining=0;
    for (final row in rows) {
      count++;
      due+=row.totalDue;
      settled+=row.totalPaid;
      remaining+=row.remaining;
      received+=row.received;
      unallocated+=row.unallocated;
    }
    return OverdueTotals(count,due,settled,remaining,received,unallocated);
  }
  List<String> get numbers => [
    due.toStringAsFixed(0), settled.toStringAsFixed(0),
    remaining.toStringAsFixed(0), '$received', '$unallocated',
  ];
}

class OverdueInstitution {
  final int id, districtId;
  final String name, districtName;
  final List<MemberDebtRow> rows;
  OverdueInstitution(this.id,this.districtId,this.name,this.districtName,
      List<MemberDebtRow> rows):rows=List.unmodifiable(rows);
  OverdueTotals get totals => OverdueTotals.fromRows(rows);
}

class OverdueDistrict {
  final int id;
  final String name;
  final List<OverdueInstitution> institutions;
  OverdueDistrict(this.id,this.name,List<OverdueInstitution> institutions)
      :institutions=List.unmodifiable(institutions);
  Iterable<MemberDebtRow> get rows => institutions.expand((g)=>g.rows);
  OverdueTotals get totals => OverdueTotals.fromRows(rows);
}

class GroupedOverdueReport {
  final DateTime asOf;
  final List<OverdueDistrict> districts;
  GroupedOverdueReport._(this.asOf,List<OverdueDistrict> districts)
      :districts=List.unmodifiable(districts);
  String get date => asOf.toIso8601String().substring(0,10);
  Iterable<OverdueInstitution> get institutions => districts.expand((d)=>d.institutions);
  List<MemberDebtRow> get rows => List.unmodifiable(districts.expand((g)=>g.rows));
  OverdueTotals get totals => OverdueTotals.fromRows(rows);
  static const detailHeaders = ['المقاطعة','المؤسسة','الاسم','المستحق (MRU)','المسوّى (MRU)','المتبقي (MRU)','المقبوض (MRU)','غير المخصص (MRU)'];
  static List<String> memberNumbers(MemberDebtRow r) => [
    r.totalDue.toStringAsFixed(0),r.totalPaid.toStringAsFixed(0),
    r.remaining.toStringAsFixed(0),'${r.received}','${r.unallocated}',
  ];
  List<List<String>> get detailRows => [
    for(final r in rows) [r.districtName,r.institutionName,r.member.name,...memberNumbers(r)],
  ];
  List<String> get detailTotal => ['','','الإجمالي العام',...totals.numbers];

  factory GroupedOverdueReport.fromRows(List<MemberDebtRow> source, DateTime asOf) {
    // IDs, not display names: two distinct schools may have the same name.
    final grouped = <int,Map<int,List<MemberDebtRow>>>{};
    final seen=<int>{};
    for (final row in source) {
      if (row.remaining <= 0) continue;
      final id=row.member.id;
      if (id!=null && !seen.add(id)) throw StateError('تكرار منتسب في كشف المتأخرات.');
      (grouped[row.member.districtId] ??= {}).putIfAbsent(row.member.institutionId,()=>[]).add(row);
    }
    final result=<OverdueDistrict>[];
    for (final e in grouped.entries) {
      final schools=<OverdueInstitution>[];
      String? districtName;
      for (final f in e.value.entries) {
        final values=f.value;
        final currentDistrictName=values.first.districtName;
        districtName ??= currentDistrictName;
        if(values.any((r)=>r.districtName!=districtName || r.institutionName!=values.first.institutionName)){
          throw StateError('تغيّرت أسماء المؤسسة أو المقاطعة أثناء إعداد الكشف.');
        }
        values.sort((a,b){
          final balance=b.remaining.compareTo(a.remaining);
          if(balance!=0) return balance;
          final name=a.member.name.compareTo(b.member.name);
          return name!=0?name:(a.member.id??0).compareTo(b.member.id??0);
        });
        schools.add(OverdueInstitution(f.key,e.key,values.first.institutionName,currentDistrictName,values));
      }
      schools.sort((a,b) {
        final name=a.name.compareTo(b.name);
        return name!=0?name:a.id.compareTo(b.id);
      });
      result.add(OverdueDistrict(e.key,districtName!,schools));
    }
    result.sort((a,b){
      final name=a.name.compareTo(b.name);
      return name!=0?name:a.id.compareTo(b.id);
    });
    return GroupedOverdueReport._(asOf,result);
  }
}
