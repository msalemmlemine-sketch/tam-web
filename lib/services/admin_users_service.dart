import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

/// Administrative credential changes; access changes use the audited SQL RPC.
class AdminUsersService {
  Future<String?> _invoke(String action, Map<String, dynamic> body) async {
    try {
      final res = await SupabaseService.client.functions.invoke(
        'admin-manage-users',
        body: {'action': action, ...body},
      );
      final data = res.data;
      if (data is Map && data['error'] != null) {
        return data['error'].toString();
      }
      return data is Map && data['ok'] == true
          ? null
          : 'لم يؤكّد الخادم إتمام العملية.';
    } on FunctionException catch (e) {
      final data = e.details;
      if (data is Map && data['error'] != null) return data['error'].toString();
      return 'فشل استدعاء الخادم (${e.status})';
    } catch (e) {
      return 'تعذر الاتصال بالخادم: $e';
    }
  }

  Future<String?> resetPassword(String cloudUserId, String newPassword) =>
      _invoke('reset_password', {
        'target_user_id': cloudUserId,
        'new_password': newPassword,
      });

  Future<String?> createUser({
    required String password,
    required String username,
    required String displayName,
    required String role,
  }) => _invoke('create_user', {
    'password': password,
    'username': username,
    'display_name': displayName,
    'role': role,
  });
}
