import 'payment_analysis.dart';

/// Transform ONLY the existing server-authorized district representative
/// snapshot, with no member names or individual payment details in the output.
/// The existing RPC returns institutions represented by visible members;
/// schools with no visible member are not inferred from another scope.
CollectionAnalysis districtCollectionFromSnapshot(
  Map<String, dynamic> snapshot,
  int year,
) {
  if (snapshot['scope'] != 'district') {
    throw StateError('لا يملك الحساب صلاحية مسؤول مقاطعة.');
  }
  final name = snapshot['institution'] as String?;
  final asOf = DateTime.parse(snapshot['as_of'] as String);
  if (name == null ||
      name.trim().isEmpty ||
      year < CollectionAnalysis.firstReportYear ||
      year > asOf.year ||
      snapshot['monthly_rate'] is! num ||
      snapshot['rates'] is! List ||
      snapshot['members'] is! List) {
    throw StateError('تعذّر التحقق من نطاق التقرير أو بيانات سياسة الاشتراك.');
  }
  final institutions = <String, Map<String, dynamic>>{};
  final members = <Map<String, dynamic>>[], payments = <Map<String, dynamic>>[];
  final booked = <Map<String, dynamic>>[], annual = <Map<String, dynamic>>[];
  for (final raw in snapshot['members'] as List) {
    final row = Map<String, dynamic>.from(raw as Map);
    final school = row['institution_name'] as String?;
    final id = row['id']?.toString();
    if (school == null ||
        school.trim().isEmpty ||
        id == null ||
        id.isEmpty ||
        row['payments'] is! List ||
        row['annual_dues'] is! List ||
        row['booked_dues'] is! List) {
      throw StateError('بيانات غير مكتملة لنطاق المقاطعة.');
    }
    final schoolId = institutions.putIfAbsent(
      school,
      () => {
        'id': 'school-${institutions.length}',
        'district_id': 'district',
        'name': school,
      },
    )['id'];
    members.add({
      'id': id,
      'district_id': 'district',
      'institution_id': schoolId,
      'joined_on': row['joined_on'],
      'membership_status': row['membership_status'],
      'status_date': row['status_date'],
      'is_archived': false,
    });
    for (final d in row['booked_dues'] as List)
      booked.add({...Map<String, dynamic>.from(d as Map), 'member_id': id});
    for (final a in row['annual_dues'] as List)
      annual.add({...Map<String, dynamic>.from(a as Map), 'member_id': id});
    final entries = row['payments'] as List;
    for (var i = 0; i < entries.length; i++) {
      payments.add({
        ...Map<String, dynamic>.from(entries[i] as Map),
        'id': '$id:$i',
        'member_id': id,
      });
    }
  }
  return CollectionAnalysis.calculate(
    from: DateTime(year),
    through: year == asOf.year ? asOf : DateTime(year, 12, 31),
    districtRows: [
      {'id': 'district', 'name': name},
    ],
    institutionRows: institutions.values.toList(),
    memberRows: members,
    paymentRows: payments,
    policy: CollectionPolicy.fromRows(
      monthly: (snapshot['monthly_rate'] as num).round(),
      rates: snapshot['rates'] as List,
      booked: booked,
      annual: annual,
      memberKey: 'member_id',
    ),
    source:
        'نطاق المقاطعة المصرح به: $name. يضم المؤسسات ذات المنتسبين المرئيين للحساب، دون دفعات غير مرتبطة أو مؤرشفين.',
    // The server intentionally returns only institutions with visible records,
    // and aggregate payment inputs. Do not expose names/receipt details or
    // claim that archived members or empty institutions have zero counts.
    operationDetailsAvailable: false,
    populationComplete: false,
    cloudVerified: false, // never allow regional office seals for a district representative
  );
}
