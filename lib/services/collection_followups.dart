/// Presentation of verified database designations and contact records.
/// Missing migration or inaccessible rows are never interpreted as no contact.
class CollectionFollowup {
  static const statusLabels = <String, String>{
    'not_contacted': 'لم يتم التواصل',
    'contacted': 'تم التواصل',
    'awaiting_response': 'في انتظار الرد',
    'commitment': 'تعهد بالمتابعة',
    'followup_due': 'يتطلب متابعة',
    'closed': 'أُغلقت المتابعة',
  };
  final String institutionId, institutionName, districtName;
  final List<String> representativeNames;
  final String? statusCode;
  final DateTime? updatedAt;
  final bool canEdit;

  CollectionFollowup({required this.institutionId, required this.institutionName,
    required this.districtName, required List<String> representativeNames,
    required this.statusCode, required this.updatedAt, required this.canEdit})
      : representativeNames = List.unmodifiable(representativeNames);

  factory CollectionFollowup.fromMap(Map<String, dynamic> row) {
    final id = row['institution_id'];
    final name = row['institution_name'];
    final district = row['district_name'];
    final names = row['representative_names'];
    final status = row['status_code'];
    final stamp = row['updated_at'];
    final edit = row['can_edit'];
    if (id is! String || id.isEmpty || name is! String || district is! String ||
        names is! List || names.any((name) => name is! String) || edit is! bool ||
        (status != null && (status is! String || !statusLabels.containsKey(status))) ||
        (stamp != null && (stamp is! String || DateTime.tryParse(stamp) == null)) ||
        (status == null) != (stamp == null)) {
      throw StateError('بيانات متابعة غير مكتملة.');
    }
    return CollectionFollowup(institutionId: id, institutionName: name,
      districtName: district, representativeNames: names.cast<String>(),
      statusCode: status as String?, updatedAt: stamp == null ? null : DateTime.parse(stamp as String),
      canEdit: edit);
  }

  String get statusLabel => statusCode == null ? 'غير موثقة بعد' : statusLabels[statusCode] ?? 'غير متاحة للتحقق';
  String get representativeLabel => representativeNames.isEmpty ? 'لا يوجد ممثل معيّن' : representativeNames.join('، ');
}

class CollectionFollowups {
  final bool available;
  final Map<String, CollectionFollowup> byInstitution;
  const CollectionFollowups.unavailable() : available = false, byInstitution = const {};
  CollectionFollowups._(Map<String, CollectionFollowup> rows) : available = true, byInstitution = Map.unmodifiable(rows);

  factory CollectionFollowups.fromRows(Object? raw) {
    if (raw is! List) throw StateError('بيانات المتابعة غير متاحة.');
    final rows = <String, CollectionFollowup>{};
    for (final item in raw) {
      if (item is! Map) throw StateError('بيانات متابعة غير مكتملة.');
      final row = CollectionFollowup.fromMap(Map<String, dynamic>.from(item));
      if (rows.containsKey(row.institutionId)) throw StateError('تكرار مؤسسة في سجل المتابعة.');
      rows[row.institutionId] = row;
    }
    return CollectionFollowups._(rows);
  }

  String statusFor(String id) => byInstitution[id]?.statusLabel ?? 'غير متاحة للتحقق';
  String representativeFor(String id) => byInstitution[id]?.representativeLabel ?? 'غير متاح للتحقق';
}
