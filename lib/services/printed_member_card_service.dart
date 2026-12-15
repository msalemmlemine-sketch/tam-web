import 'supabase_service.dart';

class PrintedMemberCardService {
  const PrintedMemberCardService();
  static const prefix = 'TAMCARD2:';
  static const publicCardPage =
      'https://msalemmlemine-sketch.github.io/tam-web/card/';

  static bool isPublicPayload(String payload) {
    final start = '$publicCardPage#';
    return payload.startsWith(start) &&
        _hex.hasMatch(payload.substring(start.length));
  }

  static final _hex = RegExp(r'^[0-9a-f]{32}$');
  static final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static String? tokenFromPayload(String input) {
    final value = input.trim();
    if (!value.startsWith(prefix) || value.length != 41) return null;
    final token = value.substring(prefix.length);
    return _hex.hasMatch(token) ? token : null;
  }

  Future<dynamic> _call(String name, Map<String, dynamic> params) async {
    final uid = SupabaseService.user?.id;
    if (uid == null) throw StateError('جلسة الحساب غير متاحة.');
    try {
      final result = await SupabaseService.client.rpc(name, params: params);
      if (SupabaseService.user?.id != uid) throw StateError('انتهت الجلسة.');
      return result;
    } catch (_) {
      throw StateError('تعذّر إجراء التحقق من البطاقة.');
    }
  }

  Future<String> issue({String? memberSyncUuid, bool rotate = false}) async {
    final target = memberSyncUuid?.trim().toLowerCase();
    if (target != null && !uuid.hasMatch(target))
      throw const FormatException('معرّف غير صالح.');
    final result = await _call('tam_get_printed_member_card', {
      if (target != null) 'p_member_sync_uuid': target,
      'p_rotate': rotate,
    });
    if (result is! Map ||
        result['token'] is! String ||
        !_hex.hasMatch(result['token'] as String))
      throw const FormatException('رمز غير صالح.');
    return '$prefix${result['token']}';
  }

  Future<({String serial, String payload})> issueNumbered({
    String? memberSyncUuid,
    bool camera = false,
    bool rotate = false,
  }) async {
    final target = memberSyncUuid?.trim().toLowerCase();
    if (target != null && !uuid.hasMatch(target)) {
      throw const FormatException('معرّف غير صالح.');
    }
    final result = await _call('tam_issue_numbered_brakna_card', {
      if (target != null) 'p_member_sync_uuid': target,
      'p_camera': camera,
      'p_rotate': rotate,
    });
    if (result is! Map ||
        result['serial'] is! String ||
        result['token'] is! String) {
      throw const FormatException('استجابة بطاقة غير صالحة.');
    }
    final serial = result['serial'] as String;
    final token = result['token'] as String;
    if (!RegExp(r'^APM05-0[1-6]-[0-9]{4,}$').hasMatch(serial) ||
        !_hex.hasMatch(token)) {
      throw const FormatException('رقم بطاقة أو رمز غير صالح.');
    }
    return (
      serial: serial,
      payload: camera ? '$publicCardPage#$token' : '$prefix$token',
    );
  }

  Future<String?> setPublic({
    required String memberSyncUuid,
    required bool enabled,
  }) async {
    final target = memberSyncUuid.trim().toLowerCase();
    if (!uuid.hasMatch(target)) throw const FormatException('معرّف غير صالح.');
    final result = await _call('tam_set_brakna_card_public', {
      'p_member_sync_uuid': target,
      'p_enable': enabled,
    });
    if (result is! Map || result['enabled'] != enabled) {
      throw const FormatException('استجابة غير صالحة.');
    }
    if (!enabled) return null;
    final token = result['token'];
    if (token is! String || !_hex.hasMatch(token)) {
      throw const FormatException('رمز غير صالح.');
    }
    return '$publicCardPage#$token';
  }

  Future<bool> verify(String payload) async {
    final value = payload.trim();
    if (isPublicPayload(value)) {
      final data = await _call('tam_get_brakna_card_public', {
        'p_token': value.substring(publicCardPage.length + 1),
      });
      return data is Map &&
          data.length == 3 &&
          ['name', 'card_number', 'workplace'].every(
            (key) => data[key] is String && (data[key] as String).isNotEmpty,
          );
    }
    final token = tokenFromPayload(payload);
    if (token == null) return false;
    final result = await _call('tam_verify_printed_member_card', {
      'p_token': token,
    });
    if (result is! Map ||
        result.length != 1 ||
        (result['status'] != 'valid' && result['status'] != 'invalid')) {
      throw const FormatException('استجابة تحقق غير صالحة.');
    }
    return result['status'] == 'valid';
  }
}
