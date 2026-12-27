import '../models/app_role.dart';
import 'cloud_config.dart';
import 'collection_followups.dart';
import 'permission_service.dart';
import 'supabase_service.dart';

class CollectionFollowupService {
  static bool get canOpen {
    final actor = PermissionService.currentUser;
    final account = SupabaseService.user?.id;
    return CloudConfig.enabled && account != null && actor?.cloudUserId == account &&
      actor?.isActive == true && actor?.mustChangePassword == false &&
      PermissionService.can(Permission.viewReports);
  }

  static bool get _canWrite => canOpen && const {
    AppRole.administrator, AppRole.organizationSecretary, AppRole.financeSecretary,
  }.contains(PermissionService.role);

  Future<CollectionFollowups> load() async {
    if (!canOpen) return const CollectionFollowups.unavailable();
    final actor = PermissionService.currentUser, account = SupabaseService.user?.id;
    bool same() => identical(actor, PermissionService.currentUser) && account == SupabaseService.user?.id && canOpen;
    try {
      final result = await SupabaseService.client.rpc('tam_list_institution_followups')
        .timeout(const Duration(seconds: 12));
      if (!same()) return const CollectionFollowups.unavailable();
      return CollectionFollowups.fromRows(result);
    } catch (_) {
      return const CollectionFollowups.unavailable();
    }
  }

  Future<void> setStatus(String institutionId, String statusCode) async {
    if (!_canWrite || !CollectionFollowup.statusLabels.containsKey(statusCode))
      throw StateError('الصلاحية أو حالة التواصل غير متاحة.');
    final actor = PermissionService.currentUser, account = SupabaseService.user?.id;
    bool same() => _canWrite && identical(actor, PermissionService.currentUser) && account == SupabaseService.user?.id;
    final allowed = await load();
    if (!same() || allowed.byInstitution[institutionId]?.canEdit != true)
      throw StateError('لا تملك صلاحية متابعة هذه المؤسسة.');
    final changed = await SupabaseService.client.rpc('tam_set_institution_followup', params:{
      'p_institution': institutionId, 'p_status': statusCode,
    }).timeout(const Duration(seconds: 15));
    if (changed is! bool || !same()) throw StateError('تعذّر التحقق من حفظ حالة التواصل.');
  }
}
