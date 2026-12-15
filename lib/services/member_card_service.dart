import 'supabase_service.dart';

/// QR values carry a random capability only. Do not persist or log them.
class MemberCardCredential {
  static const _prefix = 'TAMCARD1:';
  static final _version4 = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',
  );

  final String _token;
  final DateTime expiresAt;

  const MemberCardCredential._(this._token, this.expiresAt);

  factory MemberCardCredential.fromServer(Map<String, dynamic> raw) {
    final token = raw['token'];
    final expiry = raw['expires_at'];
    if (token is! String || !_isToken(token) || expiry is! String) {
      throw const FormatException();
    }
    final date = DateTime.tryParse(expiry);
    if (date == null || !date.isUtc) throw const FormatException();
    return MemberCardCredential._(token, date);
  }

  static bool _isToken(String token) =>
      token.length == 36 && _version4.hasMatch(token);

  /// For a local QR renderer, never an external QR generation API.
  String get qrPayload => '$_prefix$_token';

  static String? tokenFromPayload(String payload) {
    if (!payload.startsWith(_prefix) || payload.length != _prefix.length + 36) {
      return null;
    }
    final token = payload.substring(_prefix.length);
    return _isToken(token) ? token : null;
  }
}

class MemberCardService {
  const MemberCardService();

  String _requireAccount() {
    final uid = SupabaseService.user?.id;
    if (uid == null) throw StateError('جلسة الحساب غير متاحة.');
    return uid;
  }

  Future<MemberCardCredential> issue() async {
    final uid = _requireAccount();
    try {
      final raw = await SupabaseService.client.rpc('tam_issue_member_card');
      if (SupabaseService.user?.id != uid || raw is! Map<String, dynamic>) {
        throw StateError('جلسة الحساب غير متاحة.');
      }
      return MemberCardCredential.fromServer(raw);
    } catch (_) {
      // Raw exceptions can include the supplied capability and must never be shown.
      throw StateError('تعذّر إصدار البطاقة. تحقّق من اتصالك وحالة العضوية.');
    }
  }

  Future<bool> verify(String payload) async {
    final token = MemberCardCredential.tokenFromPayload(payload);
    if (token == null) return false;
    final uid = _requireAccount();
    try {
      final result = await SupabaseService.client.rpc(
        'tam_verify_member_card',
        params: {'p_token': token},
      );
      if (SupabaseService.user?.id != uid || result is! bool) {
        throw StateError('جلسة الحساب غير متاحة.');
      }
      return result;
    } catch (_) {
      throw StateError('تعذّر التحقق من البطاقة. تحقّق من اتصالك وصلاحيتك.');
    }
  }
}
