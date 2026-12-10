import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

typedef PendingMemberAccount = ({String memberKey, String name, String login});
typedef IssuedMemberAccount = ({String login, String temporaryPassword});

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

  Future<Map<String, dynamic>> _memberAction(
      String action, Map<String, dynamic> body) async {
    // No credentials or roster data are written to logs or local storage.
    final response = await SupabaseService.client.functions.invoke(
      'admin-manage-users',
      body: {'action': action, ...body},
    );
    final data = response.data;
    if (data is! Map<String, dynamic> || data['ok'] != true) {
      throw StateError('لم يؤكّد الخادم العملية.');
    }
    return data;
  }

  Future<List<PendingMemberAccount>> pendingMembers() async {
    final result = await _memberAction('list_pending_members', {});
    return (result['members'] as List)
        .map((item) => (
              memberKey: item['member_key'] as String,
              name: item['member_name'] as String,
              login: item['login_name'] as String,
            ))
        .toList(growable: false);
  }

  Future<IssuedMemberAccount> issueMember(String memberKey) async {
    final result =
        await _memberAction('issue_member', {'member_key': memberKey});
    return (
      login: result['username'] as String,
      temporaryPassword: result['temporary_password'] as String,
    );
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
  }) =>
      _invoke('create_user', {
        'password': password,
        'username': username,
        'display_name': displayName,
        'role': role,
      });
}
