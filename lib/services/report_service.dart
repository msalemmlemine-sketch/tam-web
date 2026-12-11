import '../core/database/app_database.dart';
import '../models/app_role.dart';
import '../models/member.dart';
import '../models/subscription_payment.dart';
import '../repositories/district_repository.dart';
import '../repositories/institution_repository.dart';
import '../repositories/member_repository.dart';
import 'permission_service.dart';
import 'cloud_config.dart';
import 'supabase_service.dart';
import 'subscription_ledger.dart';

class MemberDebtRow {
  final Member member;
  final String institutionName;
  final String districtName;
  final double totalDue;
  final double totalPaid;
  final double remaining;
  final int received;
  final int unallocated;

  const MemberDebtRow({
    required this.member,
    required this.institutionName,
    this.districtName = '—',
    required this.totalDue,
    required this.totalPaid,
    required this.remaining,
    this.received = 0,
    this.unallocated = 0,
  });
}

typedef MembersReportRow = ({
  Member member,
  String institutionName,
  int districtId,
  String districtName,
  int districtSortOrder,
});

typedef PaymentReportRow = ({
  SubscriptionPayment payment,
  String memberName,
  String districtName,
  String institutionName,
  DateTime effectiveDate,
  DateTime? recordedDate,
});

typedef _LedgerInputs = ({
  Map<int, int> rates,
  int fallback,
  Map<int, Map<int, int>> dues,
  Map<int, Map<int, int>> annualDues,
  Map<int, int> received,
  Map<int, Map<int, int>> receiptsByYear,
});

class ReportService {
  ReportService({
    MemberRepository? memberRepository,
    InstitutionRepository? institutionRepository,
    DistrictRepository? districtRepository,
  }) : _memberRepo = memberRepository ?? MemberRepository(),
       _institutionRepo = institutionRepository ?? InstitutionRepository(),
       _districtRepo = districtRepository ?? DistrictRepository();

  final MemberRepository _memberRepo;
  final InstitutionRepository _institutionRepo;
  final DistrictRepository _districtRepo;

  /// Finance readers see aggregate reports. A member can request only their
  /// own detailed account. No report creates monthly dues or writes data.
  Future<SubscriptionLedger> ledgerForMember(
    Member member, {
    DateTime? referenceDate,
  }) async {
    final id = member.id;
    if (id == null) throw ArgumentError('A saved member is required');
    final user = PermissionService.currentUser;
    if (user == null ||
        !user.isActive ||
        !(user.memberId == id ||
            PermissionService.can(Permission.viewReports))) {
      throw StateError('لا تملك صلاحية عرض الوضعية المالية لهذا المنتسب');
    }
    final asOf = referenceDate ?? DateTime.now();
    return _buildLedger(member, asOf, await _ledgerInputs(asOf, memberId: id));
  }

  // The same reviewed policy backs the scoped representative snapshot.
  // Keep the SQLite ledger usable while disconnected or before rollout.
  Future<Map<String, dynamic>?> _cloudPolicy(int year) async {
    if (!CloudConfig.enabled || SupabaseService.session == null) return null;
    try {
      final answer = await SupabaseService.client
          .rpc('tam_ledger_inputs', params: {'until_year': year})
          .timeout(const Duration(seconds: 3));
      return answer == null ? null : Map<String, dynamic>.from(answer as Map);
    } catch (_) {
      return null;
    }
  }

  Future<_LedgerInputs> _ledgerInputs(DateTime asOf, {int? memberId}) async {
    final db = await AppDatabase.instance.database;
    final ref = calendarDay(asOf);
    final cloudPolicy = await _cloudPolicy(ref.year);
    // The transaction keeps all receipt, rate and allocation reads on the
    // same snapshot if a cloud refresh runs concurrently.
    return db.transaction((txn) async {
      final config = await txn.query(
        'subscription_settings',
        columns: ['setting_value'],
        where: 'setting_key = ?',
        whereArgs: ['monthly_amount'],
        limit: 1,
      );
      final fallback = config.isEmpty
          ? defaultMonthlySubscription
          : ledgerUnits(
              num.tryParse(config.single['setting_value'].toString()) ??
                  defaultMonthlySubscription,
            );
      final rates = <int, int>{
        for (final row in await txn.query(
          'subscription_rates',
          where: 'due_year >= ? AND due_year <= ?',
          whereArgs: [subscriptionBaselineYear, ref.year],
        ))
          periodKey(row['due_year'] as int, row['due_month'] as int):
              ledgerUnits(row['amount']),
      };
      final dues = <int, Map<int, int>>{};
      for (final row in await txn.query(
        'subscription_dues',
        columns: ['member_id', 'due_year', 'due_month', 'amount'],
        where: memberId == null
            ? 'due_year >= ? AND due_year <= ?'
            : 'due_year >= ? AND due_year <= ? AND member_id = ?',
        whereArgs: [
          subscriptionBaselineYear,
          ref.year,
          if (memberId != null) memberId,
        ],
      )) {
        final key = periodKey(row['due_year'] as int, row['due_month'] as int);
        (dues[row['member_id'] as int] ??= {})[key] = ledgerUnits(
          row['amount'],
        );
      }
      final annualDues = <int, Map<int, int>>{};
      if (cloudPolicy != null) {
        rates
          ..clear()
          ..addAll(readSubscriptionPeriodAmounts(cloudPolicy['rates']));
        dues.clear();
        final members = await txn.query(
          'members',
          columns: ['id', 'sync_uuid'],
          where: memberId == null ? null : 'id=?',
          whereArgs: memberId == null ? null : [memberId],
        );
        final ids = {for (final m in members) m['sync_uuid']: m['id'] as int};
        for (final row in cloudPolicy['annual_dues'] as List? ?? const []) {
          final id = ids[row['member_sync_uuid']];
          if (id != null) {
            (annualDues[id] ??= {}).addAll(readAnnualDues([row]));
          }
        }
        for (final row in cloudPolicy['booked_dues'] as List) {
          final id = ids[row['member_sync_uuid']];
          if (id != null) {
            (dues[id] ??= {}).addAll(readSubscriptionPeriodAmounts([row]));
          }
        }
      }
      final received = <int, int>{};
      final receiptsByYear = <int, Map<int, int>>{};
      for (final raw in await txn.query(
        'subscription_payments',
        columns: [
          'id',
          'member_id',
          'payment_year',
          'payment_month',
          'payment_date',
          'subscription_amount',
          'created_at',
        ],
        where: memberId == null
            ? 'member_id IS NOT NULL AND voided_at IS NULL'
            : 'member_id = ? AND voided_at IS NULL',
        whereArgs: memberId == null ? null : [memberId],
      )) {
        final payment = SubscriptionPayment.fromMap(raw);
        if (!countsInSubscriptionLedger(payment, ref)) continue;
        final id = payment.memberId!;
        final amount = ledgerUnits(payment.subscriptionAmount);
        (receiptsByYear[id] ??= {}).update(
          payment.paymentYear,
          (n) => n + amount,
          ifAbsent: () => amount,
        );
        received.update(
          id,
          (n) => n + ledgerUnits(payment.subscriptionAmount),
          ifAbsent: () => ledgerUnits(payment.subscriptionAmount),
        );
      }
      return (
        rates: rates,
        fallback: cloudPolicy == null
            ? fallback
            : ledgerUnits(cloudPolicy['monthly_rate']),
        dues: dues,
        annualDues: annualDues,
        received: received,
        receiptsByYear: receiptsByYear,
      );
    });
  }

  SubscriptionLedger _buildLedger(
    Member member,
    DateTime asOf,
    _LedgerInputs inputs,
  ) => SubscriptionLedger.calculate(
    member: member,
    asOf: asOf,
    rates: inputs.rates,
    bookedDues: inputs.dues[member.id] ?? const {},
    annualDues: inputs.annualDues[member.id] ?? const {},
    allocations: const {},
    fallbackMonthlyRate: inputs.fallback,
    received: inputs.received[member.id] ?? 0,
    allocatedAcrossAllPeriods: 0,
    receiptsByYear: inputs.receiptsByYear[member.id] ?? const {},
  );

  Future<List<MemberDebtRow>> overdueReport({
    DateTime? referenceDate,
    int? districtId,
    int? institutionId,
  }) async {
    if (PermissionService.currentUser?.isActive != true) {
      throw StateError('يلزم حساب نشط.');
    }
    PermissionService.require(Permission.viewReports);
    final asOf = referenceDate ?? DateTime.now();
    final members = await membersReport(
      districtId: districtId,
      institutionId: institutionId,
    );
    final inputs = await _ledgerInputs(asOf);
    final rows = <MemberDebtRow>[];
    for (final row in members) {
      final ledger = _buildLedger(row.member, asOf, inputs);
      if (ledger.remaining <= 0) continue;
      rows.add(
        MemberDebtRow(
          member: row.member,
          institutionName: row.institutionName,
          districtName: row.districtName,
          totalDue: ledger.due.toDouble(),
          totalPaid: ledger.settled.toDouble(),
          remaining: ledger.remaining.toDouble(),
          received: ledger.received,
          unallocated: ledger.unallocated,
        ),
      );
    }
    rows.sort((a, b) => b.remaining.compareTo(a.remaining));
    return rows;
  }

  Future<List<MembersReportRow>> membersReport({
    int? institutionId,
    int? districtId,
  }) async {
    if (PermissionService.currentUser?.isActive != true) {
      throw StateError('يلزم حساب نشط.');
    }
    PermissionService.require(Permission.viewReports);
    final institutions = {
      for (final i in await _institutionRepo.getAll()) i.id: i,
    };
    final districts = {for (final d in await _districtRepo.getAll()) d.id: d};
    final members = <Member>[];
    const pageSize = 1000;
    while (true) {
      final page = await _memberRepo.search(
        institutionId: institutionId,
        districtId: districtId,
        limit: pageSize,
        offset: members.length,
      );
      members.addAll(page);
      if (page.length < pageSize) break;
    }
    return [
      for (final m in members)
        if (districtId == null || m.districtId == districtId)
          (
            member: m,
            institutionName: institutions[m.institutionId]?.name ?? '—',
            districtId: m.districtId,
            districtName: districts[m.districtId]?.name ?? '—',
            districtSortOrder: districts[m.districtId]?.sortOrder ?? 0,
          ),
    ];
  }

  Future<List<PaymentReportRow>> paymentsReport({
    required DateTime from,
    required DateTime through,
  }) async {
    if (PermissionService.currentUser?.isActive != true) {
      throw StateError('يلزم حساب نشط.');
    }
    PermissionService.require(Permission.viewReports);
    final start = calendarDay(from), end = calendarDay(through);
    if (end.isBefore(start))
      throw ArgumentError('Invalid payment report range');
    final db = await AppDatabase.instance.database;
    final raw = await db.rawQuery(
      '''
      SELECT p.*, m.name AS current_member_name, d.name AS district_name, i.name AS institution_name
      FROM subscription_payments p
      LEFT JOIN members m ON m.id = p.member_id
      LEFT JOIN districts d ON d.id = m.district_id
      LEFT JOIN institutions i ON i.id = m.institution_id
      WHERE p.voided_at IS NULL AND (p.payment_year BETWEEN ? AND ? OR
            SUBSTR(p.payment_date, 1, 10) BETWEEN ? AND ?)
    ''',
      [
        start.year,
        end.year,
        start.toIso8601String().substring(0, 10),
        end.toIso8601String().substring(0, 10),
      ],
    );
    final rows = <PaymentReportRow>[];
    for (final entry in raw) {
      final payment = SubscriptionPayment.fromMap(entry);
      final date = paymentReportDate(payment);
      final recordedDate = DateTime.tryParse(payment.paymentDate ?? '');
      if (date.isBefore(start) || date.isAfter(end)) continue;
      rows.add((
        payment: payment,
        memberName:
            entry['current_member_name'] as String? ??
            payment.memberName ??
            'غير مطابق',
        districtName: entry['district_name'] as String? ?? '—',
        institutionName: entry['institution_name'] as String? ?? '—',
        effectiveDate: date,
        recordedDate: recordedDate == null ? null : calendarDay(recordedDate),
      ));
    }
    rows.sort((a, b) {
      // The journal is chronological across the screen, CSV and PDF.
      // Missing dates use the existing period-end fallback.
      final byDate = a.effectiveDate.compareTo(b.effectiveDate);
      return byDate != 0
          ? byDate
          : (a.payment.id ?? 0).compareTo(b.payment.id ?? 0);
    });
    return rows;
  }
}
