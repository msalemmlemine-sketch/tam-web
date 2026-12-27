import 'package:tam_mobile/services/payment_analysis.dart';

/// Representative scale and punctuation, entirely synthetic records.
CollectionAnalysis reviewFixture() {
  final districts = [
    for (var n=0; n<6; n++) {'id':'d$n','name':'مقاطعة النموذج ${n+1}'},
  ];
  final institutions = [
    for (var n=0; n<43; n++)
      {'id':'i$n','district_id':'d${n%6}', 'name': n.isEven ? 'إ.  مؤسسة الاختبار ${n+1}' : 'ثانوية النموذج ${n+1}'},
  ];
  final members = <Map<String,dynamic>>[];
  final payments = <Map<String,dynamic>>[];
  for (var n=0; n<26; n++) {
    for (var m=0; m<(n==25?3:1); m++) {
      final key='m$n-$m';
      members.add({'id':key,'name':'منتسب تجريبي ${n+1}-${m+1}','district_id':'d${n%6}','institution_id':'i$n','created_at':'2026-01-01','is_archived':false,'membership_status':'active'});
      if(n<10){
        final amount=n<5?1200:600;
        payments.add({'id':'p$n-$m','payment_method':'cash','member_id':key,'payment_year':2026,'payment_month':10,'payment_date':'2026-10-15','created_at':'2026-10-15','subscription_amount':amount,'card_fee':0,'total_amount':amount});
      }
    }
  }
  return CollectionAnalysis.calculate(
    from: DateTime(2026), through: DateTime(2026,12,26),
    districtRows: districts,institutionRows: institutions,memberRows: members,
    paymentRows: payments,policy: const CollectionPolicy(monthly:100),source:'بيانات تجريبية غير حقيقية',
  );
}
