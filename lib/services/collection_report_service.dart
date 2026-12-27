import '../core/database/app_database.dart';
import '../models/app_role.dart';
import 'cloud_config.dart';
import 'collection_followups.dart';
import 'collection_followup_service.dart';
import 'payment_analysis.dart';
import 'permission_service.dart';
import 'subscription_ledger.dart';
import 'supabase_service.dart';

/// Read-only. Cloud reads use the user's existing RLS permissions and only
/// request fields needed for the report and receipt reconciliation. The full
/// export permission is required before requesting names, and phone numbers
/// and payment account references are not queried.
class CollectionReportService {
  Future<List<Map<String, dynamic>>> _pages(
    String table,
    String columns,
    int year,
  ) async {
    final result = <Map<String, dynamic>>[];
    String? after;
    while (true) {
      var q = SupabaseService.client.from(table).select(columns);
      if (table == 'subscription_payments')
        q = q
            .gte('payment_year', CollectionAnalysis.firstReportYear)
            .lte('payment_year', year);
      if (after != null) q = q.gt('id', after);
      final response = await q
          .order('id', ascending: true)
          .limit(250)
          .timeout(const Duration(seconds: 20));
      if (response.isEmpty) break;
      result.addAll(response.map((r) => Map<String, dynamic>.from(r)));
      final next = response.last['id']?.toString();
      if (next == null || next == after)
        throw StateError('تعذر استكمال صفحات البيانات.');
      after = next;
    }
    return result;
  }

  static const _districtFields = 'id,sync_uuid,name';
  static const _institutionFields = 'id,district_id,name';
  static const _memberFields =
      'id,sync_uuid,district_id,institution_id,name,joined_on,membership_status,status_date,is_archived,created_at';
  static const _paymentFields =
      'id,sync_uuid,member_id,member_name,payment_year,payment_month,payment_date,payment_method,subscription_amount,card_fee,total_amount,created_at,voided_at';

  Future<CollectionAnalysis> load({
    required DateTime from,
    required DateTime through,
  }) async {
    final current = PermissionService.currentUser;
    if (current == null || !current.isActive || current.mustChangePassword) {
      throw StateError('يلزم حساب مخوّل للتقارير.');
    }
    PermissionService.require(Permission.viewReports);
    PermissionService.require(Permission.exportLists);
    final year = from.year;
    if (year < CollectionAnalysis.firstReportYear ||
        year != through.year ||
        year > DateTime.now().year) {
      throw ArgumentError(
        'اختَر فترة ضمن سنة واحدة من 2026 إلى السنة الحالية.',
      );
    }
    final actor = PermissionService.currentUser;
    final account = SupabaseService.user?.id;
    bool sameActor() =>
        identical(actor, PermissionService.currentUser) &&
        account == SupabaseService.user?.id;
    if (CloudConfig.enabled &&
        account != null &&
        actor?.cloudUserId == account) {
      var denied = false;
      try {
        final profile = await SupabaseService.client
            .from('profiles')
            .select('role,is_active,must_change_password')
            .eq('id', account)
            .maybeSingle()
            .timeout(const Duration(seconds: 10));
        if ((profile?['role'] != actor?.role.key &&
             !(profile?['role'] == 'admin' && actor?.role == AppRole.administrator)) ||
            profile?['is_active'] != true ||
            profile?['must_change_password'] == true) {
          denied = true;
          throw StateError('لم تُعتمد صلاحية الحساب السحابي.');
        }
        final datasets = await Future.wait([
          _pages('districts', _districtFields, year),
          _pages('institutions', _institutionFields, year),
          _pages('members', _memberFields, year),
          _pages('subscription_payments', _paymentFields, year),
        ]);
        final rawPolicy = await SupabaseService.client
            .rpc('tam_ledger_inputs', params: {'until_year': through.year})
            .timeout(const Duration(seconds: 15));
        if (!sameActor()) throw StateError('تغيّر الحساب.');
        final policy = Map<String, dynamic>.from(rawPolicy as Map);
        // A missing policy is not interpreted as a zero rate.
        if (policy['monthly_rate'] is! num ||
            policy['rates'] is! List ||
            policy['booked_dues'] is! List ||
            policy['annual_dues'] is! List) {
          throw StateError('سياسة المستحقات غير مكتملة.');
        }
        final members = datasets[2];
        // The ledger policy keys are stable sync UUIDs; aggregate members by
        // cloud ID, translating policy rows first.
        final memberIds = {for (final m in members) m['sync_uuid']: m['id']};
        List<Map<String, dynamic>> remap(List rows) => [
          for (final r in rows)
            if (memberIds[r['member_sync_uuid']] != null)
              {
                ...Map<String, dynamic>.from(r as Map),
                'member_id': memberIds[r['member_sync_uuid']],
              },
        ];
        final db = await AppDatabase.instance.database;
        final pendingRows = await db.rawQuery(
          'SELECT COUNT(*) AS n FROM sync_outbox WHERE synced_at IS NULL',
        );
        final pending = pendingRows.single['n'] as int;
        if (!sameActor()) throw StateError('تغيّر الحساب.');
        var followups = const CollectionFollowups.unavailable();
        try {
          followups = await CollectionFollowupService().load();
        } catch (_) {
          // Missing or inaccessible follow-up data is not an observed status.
        }
        if (!sameActor()) throw StateError('تغيّر الحساب.');
        return CollectionAnalysis.calculate(
          from: from,
          through: through,
          districtRows: datasets[0],
          institutionRows: datasets[1],
          memberRows: members,
          paymentRows: datasets[3],
          policy: CollectionPolicy.fromRows(
            monthly: ledgerUnits(policy['monthly_rate']),
            rates: policy['rates'] as List,
            booked: remap(policy['booked_dues'] as List),
            annual: remap(policy['annual_dues'] as List),
            memberKey: 'member_id',
          ),
          source: 'قراءة مباشرة من قاعدة السحابة وفق صلاحيات الحساب',
          // The existing three-seal workflow is restricted to a verified
          // administrator. A local fallback or an officer's own role is never
          // silently promoted to three seals.
          cloudVerified:
              profile?['role'] == 'administrator' &&
              actor?.role == AppRole.administrator,
          accountId: account,
          pending: pending,
          followups: followups,
        );
      } catch (_) {
        if (denied) throw StateError('الحساب السحابي غير مخوّل للتقارير.');
        if (!sameActor()) throw StateError('تغيّر الحساب أثناء إعداد التقرير.');
        // Available offline, explicitly a draft; no fabricated cloud verification.
      }
    }
    if (CloudConfig.enabled) throw StateError('يلزم اتصال السحابة المؤكد؛ تعذّر قراءة التقرير.');
    final db = await AppDatabase.instance.database;
    final result = await db.transaction((tx) async {
      List<Map<String, dynamic>> maps(List<Map<String, Object?>> rows) =>
          rows.map((r) => Map<String, dynamic>.from(r)).toList();
      final rates = await tx.query(
        'subscription_rates',
        columns: ['due_year', 'due_month', 'amount'],
      );
      final booked = await tx.query(
        'subscription_dues',
        columns: ['member_id', 'due_year', 'due_month', 'amount'],
      );
      final settings = await tx.query(
        'subscription_settings',
        columns: ['setting_value'],
        where: 'setting_key=?',
        whereArgs: ['monthly_amount'],
        limit: 1,
      );
      final fallback = settings.isEmpty
          ? defaultMonthlySubscription
          : ledgerUnits(
              num.tryParse(settings.single['setting_value'].toString()) ??
                  defaultMonthlySubscription,
            );
      final pending =
          (await tx.rawQuery(
                'SELECT COUNT(*) AS n FROM sync_outbox WHERE synced_at IS NULL',
              )).single['n']
              as int;
      return CollectionAnalysis.calculate(
        from: from,
        through: through,
        districtRows: maps(
          await tx.query('districts', columns: _districtFields.split(',')),
        ),
        institutionRows: maps(
          await tx.query(
            'institutions',
            columns: _institutionFields.split(','),
          ),
        ),
        memberRows: maps(
          await tx.query('members', columns: _memberFields.split(',')),
        ),
        paymentRows: maps(
          await tx.query(
            'subscription_payments',
            columns: _paymentFields.split(','),
            where: 'payment_year BETWEEN ? AND ?',
            whereArgs: [CollectionAnalysis.firstReportYear, year],
          ),
        ),
        policy: CollectionPolicy.fromRows(
          monthly: fallback,
          rates: rates,
          booked: booked,
          memberKey: 'member_id',
        ),
        source: 'النسخة المحلية (تقديرية؛ لم يتم التحقق من سياسة السحابة والاستحقاقات السنوية)',
        pending: pending,
        // A cloud-enabled offline draft cannot newly export identifiable
        // operations or make definitive claims about the cloud population.
        operationDetailsAvailable: !CloudConfig.enabled,
        populationComplete: !CloudConfig.enabled,
        allowLocalReceiptKey: !CloudConfig.enabled,
      );
    });
    if (!sameActor()) throw StateError('تغيّر الحساب أثناء إعداد التقرير.');
    return result;
  }
}
