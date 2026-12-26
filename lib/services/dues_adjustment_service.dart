import '../core/database/app_database.dart';
import '../models/app_role.dart';
import 'cloud_config.dart';
import 'permission_service.dart';
import 'supabase_service.dart';

/// Central, audited financial adjustments. Never modify the offline cache or
/// create compensating cash receipts to waive dues.
class DuesAdjustmentService {
  static bool get canManage =>
      PermissionService.role == AppRole.administrator &&
      PermissionService.currentUser?.isActive == true &&
      PermissionService.currentUser?.mustChangePassword == false;

  String _authorize() {
    final actor = PermissionService.currentUser;
    final account = SupabaseService.user?.id;
    if (!canManage) throw StateError('TAM_DUES_ADMIN_REQUIRED');
    if (!CloudConfig.enabled ||
        account == null ||
        actor?.cloudUserId != account) {
      throw StateError('TAM_DUES_CLOUD_REQUIRED');
    }
    return account;
  }

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> params,
  ) async {
    final account = _authorize();
    final value = await SupabaseService.client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 20));
    if (SupabaseService.user?.id != account ||
        !canManage ||
        PermissionService.currentUser?.cloudUserId != account) {
      throw StateError('TAM_DUES_ACCOUNT_CHANGED');
    }
    return Map<String, dynamic>.from(value as Map);
  }

  Future<String> memberKey(int memberId) async {
    final account = _authorize();
    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      'members',
      columns: ['sync_uuid'],
      where: 'id=?',
      whereArgs: [memberId],
      limit: 1,
    );
    final key = rows.isEmpty ? null : rows.single['sync_uuid'] as String?;
    if (account != _authorize() || key == null || key.isEmpty) {
      throw StateError('TAM_DUES_MEMBER_UNAVAILABLE');
    }
    return key;
  }

  Future<Map<String, dynamic>> preview(String member, int year, int month) =>
      _call('tam_preview_monthly_debt', {
        'p_member': member,
        'p_year': year,
        'p_month': month,
      });

  Future<Map<String, dynamic>> waive(
    String member,
    int year,
    int month,
    String revision,
    String reason,
  ) => _call('tam_waive_monthly_debt', {
    'p_member': member,
    'p_year': year,
    'p_month': month,
    'p_revision': revision,
    'p_reason': reason,
  });

  Future<Map<String, dynamic>> rate() =>
      _call('tam_ledger_inputs', {'until_year': DateTime.now().year});

  Future<Map<String, dynamic>> changeRate(
    DateTime effective,
    int amount,
    num expected,
    String reason,
  ) => _call('tam_change_future_monthly_rate', {
    'p_effective': effective.toIso8601String().substring(0, 10),
    'p_amount': amount,
    'p_expected': expected,
    'p_reason': reason,
  });

  static String readable(Object error) {
    final message = error.toString();
    const messages = {
      'TAM_DUES_ADMIN_REQUIRED': 'تقتصر العملية على مدير النظام.',
      'TAM_DUES_CLOUD_REQUIRED':
          'يلزم تسجيل الدخول السحابي والاتصال بالإنترنت.',
      'TAM_DUES_ACCOUNT_CHANGED':
          'تغيّر الحساب. حدّث البيانات للتحقق من النتيجة.',
      'TAM_DUES_MEMBER_UNAVAILABLE':
          'تعذّر العثور على المنتسب في السحابة أو أنه مؤرشف.',
      'TAM_DUES_PROTECTED_ANNUAL_CATEGORY': 'هذه السنة خاضعة للفئة السنوية الخاصة المعتمدة؛ لا يجوز تجاوزها بإعفاء شهري.',
      'TAM_DUES_PREVIEW_STALE':
          'تغيّرت الوضعية المالية منذ المعاينة؛ أعد تحميلها قبل الحفظ.',
      'TAM_DUES_NOT_OUTSTANDING': 'لا يوجد دين متبقٍ في الفترة المختارة.',
      'TAM_DUES_CLOSED_PERIOD':
          'الفترة مغلقة ماليًا؛ لا يمكن تعديل الاستحقاق فيها.',
      'TAM_DUES_REASON_REQUIRED': 'يلزم سبب واضح بين 5 و250 حرفًا.',
      'TAM_DUES_INVALID_PERIOD': 'اختر فترة صالحة من 2026 إلى الآن.',
      'TAM_DUES_INVALID_FUTURE_RATE':
          'يجب اختيار شهر مستقبلي ومبلغ صحيح غير سالب.',
      'TAM_DUES_UNCHANGED_RATE': 'المبلغ الجديد مطابق للمبلغ الحالي.',
      'TAM_DUES_FUTURE_RATE_CONFLICT':
          'يوجد معدل مستقبلي معتمد لهذه الفترة؛ راجع الجدول قبل تغييره.',
    };
    for (final entry in messages.entries) {
      if (message.contains(entry.key)) return entry.value;
    }
    if (message.contains('PGRST202') || message.contains('42883')) {
      return 'خدمة تعديل الاشتراكات لم تُفعّل في قاعدة السحابة بعد.';
    }
    return 'تعذر تأكيد العملية. حدّث البيانات قبل إعادة المحاولة.';
  }
}
