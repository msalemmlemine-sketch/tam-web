import 'cloud_config.dart';
import 'supabase_service.dart';

class CloudAdminService {
  const CloudAdminService();

  static String? provisionCursor;

  Future<void> provisionMember(String memberSyncUuid) async {
    if (!CloudConfig.enabled || SupabaseService.session == null) {
      throw StateError('لا توجد جلسة Supabase.');
    }
    final result = await SupabaseService.client.functions.invoke(
      'provision-member',
      body: {'member_sync_uuid': memberSyncUuid},
    );
    final data = result.data;
    if (data is! Map || data['ok'] != true || data['user_id'] is! String) {
      throw StateError('تعذر تجهيز حساب المنتسب سحابيًا.');
    }
  }
}
