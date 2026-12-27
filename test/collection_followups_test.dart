import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/collection_followups.dart';

Map<String,dynamic> row(String id,{Object? status,Object? updated,List<String> names=const [],bool edit=false})=>{
  'institution_id':id,'institution_name':'إ.  مدرسة تجريبية','district_name':'مقاطعة اختبار',
  'representative_names':names,'status_code':status,'updated_at':updated,'can_edit':edit,
};
void main(){
  test('verified records preserve exact names and distinguish unknown/unassigned/contacted',(){
    final followups=CollectionFollowups.fromRows([
      row('id-1',status:'contacted',updated:'2026-12-27T00:00:00Z',names:['ممثل  أول','ممثل ثان'],edit:true),
      row('id-2'),
    ]);
    expect(followups.available,isTrue);
    expect(followups.byInstitution['id-1']!.institutionName,'إ.  مدرسة تجريبية');
    expect(followups.byInstitution['id-1']!.representativeNames,['ممثل  أول','ممثل ثان']);
    expect(followups.statusFor('id-1'),'تم التواصل');
    expect(followups.representativeFor('id-1'),'ممثل  أول، ممثل ثان');
    expect(followups.byInstitution['id-1']!.canEdit,isTrue);
    expect(followups.statusFor('id-2'),'غير موثقة بعد');
    expect(followups.representativeFor('id-2'),'لا يوجد ممثل معيّن');
    expect(followups.statusFor('unknown'),'غير متاحة للتحقق');
    expect(const CollectionFollowups.unavailable().representativeFor('id-1'),'غير متاح للتحقق');
  });
  test('corrupt/duplicate contact records fail closed',(){
    expect(()=>CollectionFollowups.fromRows([row('same'),row('same')]),throwsStateError);
    expect(()=>CollectionFollowups.fromRows([row('id',status:'bogus',updated:'2026-12-27')]),throwsStateError);
    expect(()=>CollectionFollowups.fromRows([row('id',status:'contacted')]),throwsStateError);
    expect(()=>CollectionFollowups.fromRows(null),throwsStateError);
  });
}
