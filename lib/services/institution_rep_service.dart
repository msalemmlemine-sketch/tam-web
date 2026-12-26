import 'supabase_service.dart';
import 'cloud_config.dart';
import 'permission_service.dart';
import '../models/app_role.dart';
import 'payment_analysis.dart';
import 'district_collection.dart';

class InstitutionRepService {
  Future<DistrictCollectionReport?> districtCollection(int year) async {
    final actor = SupabaseService.user?.id;
    if (actor == null || !canUseSnapshot(actor)) return null;
    final result = await SupabaseService.client.rpc('my_institution_snapshot');
    if (result == null || !canUseSnapshot(actor)) return null;
    final raw = Map<String, dynamic>.from(result as Map);
    if (raw['scope'] != 'district') return null;
    final analysis = districtCollectionFromSnapshot(raw, year);
    if (!canUseSnapshot(actor)) return null;
    return DistrictCollectionReport._(
      raw['institution'] as String,
      actor,
      analysis,
    );
  }

  static bool canUseSnapshot(String sessionId) {
    final local = PermissionService.currentUser;
    return CloudConfig.enabled &&
        SupabaseService.user?.id == sessionId &&
        local?.cloudUserId == sessionId &&
        local?.isActive == true &&
        local?.mustChangePassword == false &&
        PermissionService.role == AppRole.member;
  }
}
class DistrictCollectionReport {
  final String district, accountId;
  final CollectionAnalysis analysis;
  const DistrictCollectionReport._(
    this.district,
    this.accountId,
    this.analysis,
  );
}
