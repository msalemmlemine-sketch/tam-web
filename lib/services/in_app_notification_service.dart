import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

enum InAppNotificationKind {
  paymentRecorded('payment_recorded', 'تم تسجيل دفعة'),
  receiptReady('receipt_ready', 'إيصال الدفع جاهز'),
  arrearsReminder('arrears_reminder', 'تذكير بالاشتراك'),
  unionNotice('union_notice', 'تعميم نقابي'),
  administrativeReply('administrative_reply', 'رد إداري'),
  unknown('', 'إشعار جديد');

  const InAppNotificationKind(this.wireValue, this.arabicTitle);
  final String wireValue;
  final String arabicTitle;

  static InAppNotificationKind fromWire(String value) => values.firstWhere(
    (kind) => kind.wireValue == value,
    orElse: () => unknown,
  );
}

class InAppNotification {
  const InAppNotification({
    required this.id,
    required this.kind,
    required this.createdAt,
    this.readAt,
  });

  factory InAppNotification.fromJson(Map<String, dynamic> row) {
    final readAt = row['read_at'] as String?;
    return InAppNotification(
      id: row['id'] as String,
      kind: InAppNotificationKind.fromWire(row['kind'] as String),
      createdAt: DateTime.parse(row['created_at'] as String).toUtc(),
      readAt: readAt == null ? null : DateTime.parse(readAt).toUtc(),
    );
  }

  final String id;
  final InAppNotificationKind kind;
  final DateTime createdAt;
  final DateTime? readAt;
  bool get isRead => readAt != null;
}

class InAppNotificationService {
  InAppNotificationService({SupabaseClient? client}) : _clientOverride = client;

  final SupabaseClient? _clientOverride;
  SupabaseClient get _client => _clientOverride ?? SupabaseService.client;

  /// Latest page only; the badge count is separate and covers the entire inbox.
  Future<List<InAppNotification>> latest() async {
    final user = _client.auth.currentUser;
    if (user == null) return const [];
    final rows = await _client
        .from('in_app_notifications')
        .select('id,kind,created_at,read_at')
        .eq('user_id', user.id)
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(100);
    if (_client.auth.currentUser?.id != user.id) return const [];
    return rows.map(InAppNotification.fromJson).toList(growable: false);
  }

  Future<int> unreadCount() async {
    final user = _client.auth.currentUser;
    if (user == null) return 0;
    final count = await _client
        .from('in_app_notifications')
        .count(CountOption.exact)
        .eq('user_id', user.id)
        .isFilter('read_at', null);
    return _client.auth.currentUser?.id == user.id ? count : 0;
  }

  Future<bool> markRead(String id) async {
    final user = _client.auth.currentUser;
    if (user == null) return false;
    final result = await _client.rpc(
      'mark_in_app_notification_read',
      params: {'p_id': id},
    );
    return _client.auth.currentUser?.id == user.id && result == true;
  }
}
