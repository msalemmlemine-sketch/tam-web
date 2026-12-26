import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/services/permission_service.dart';
import 'package:tam_mobile/services/export_service.dart';
import 'package:tam_mobile/services/overdue_grouping.dart';
import '../overdue_grouping_test.dart' show overdueFixtures;
import 'test_helper.dart';

void main(){
  test('outputs district and institutional detail and reconciled total in Arabic PDF',() async{
    final db=await openFreshTestDatabase();
    PermissionService.currentUser=const AppUser(id:1,username:'fixture',passwordHash:'',passwordSalt:'',
      displayName:'Fixture',role:AppRole.administrator,mustChangePassword:false,failedAttempts:0);
    try{
      final report=GroupedOverdueReport.fromRows(overdueFixtures(),DateTime(2026,12,26));
      final service=ExportService();
      final sections=service.overdueSections(report);
      expect(sections.where((s)=>s.title.startsWith('المؤسسة:')).length,3);
      expect(sections.last.totalsRow![3],'1100');
      final bytes=await service.buildGroupedOverduePdf(report,loadCollectionPhone:() async=>'22222222');
      expect(String.fromCharCodes(bytes.take(5)),'%PDF-');
      if(Platform.environment['TAM_OVERDUE_QA'] case final path?) {
        await File(path).writeAsBytes(bytes);
      }
      PermissionService.currentUser=null;
      await expectLater(service.buildGroupedOverduePdf(report,loadCollectionPhone:() async=>'22222222'),throwsA(anything));
    }finally{
      PermissionService.currentUser=null;
      await closeTestDatabase(db);
    }
  });
}
