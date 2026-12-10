import 'supabase_service.dart';

typedef PendingMemberAccount = ({String memberKey, String name, String login});
typedef IssuedMemberAccount = ({String login, String temporaryPassword});

class MemberAccessActivationService {
  Future<Map<String, dynamic>> _memberAction(
      String action, Map<String, dynamic> body) async {
    // No credentials or roster data are written to logs or local storage.
    final response = await SupabaseService.client.functions.invoke(
      'issue-member-access',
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
}
