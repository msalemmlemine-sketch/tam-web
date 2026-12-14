import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/member.dart';
import '../models/subscription_payment.dart';
import 'subscription_ledger.dart';
import 'supabase_service.dart';

typedef AuditRow = Map<String, dynamic>;

abstract interface class UnionAuditReader {
  Future<void> checkAccess(String userId);
  Future<UnionAuditSnapshot> load(String userId);
}

const auditRequestTimeout = Duration(seconds: 15);

class UnionAuditService implements UnionAuditReader {
  UnionAuditService({SupabaseClient? client})
      : _client = client ?? SupabaseService.client;

  final SupabaseClient _client;

  @override
  Future<void> checkAccess(String userId) async {
    if (_client.auth.currentUser?.id != userId) {
      throw StateError('تغيّرت جلسة الدخول.');
    }
    final row = await _client
        .from('profiles')
        .select('role,is_active,must_change_password,is_union_auditor')
        .eq('id', userId)
        .maybeSingle()
        .timeout(auditRequestTimeout);
    if (row?['role'] != 'member' ||
        row?['is_active'] != true ||
        row?['must_change_password'] != false ||
        row?['is_union_auditor'] != true ||
        _client.auth.currentUser?.id != userId) {
      throw StateError('صلاحية المراقب غير مفعّلة.');
    }
  }

  Future<List<AuditRow>> _read(String table, String columns) async {
    final rows = <AuditRow>[];
    const size = 500;
    Object? after;
    while (true) {
      final query = _client.from(table).select(columns);
      final filtered = after == null ? query : query.gt('id', after);
      final page =
          await filtered.order('id', ascending: true).limit(size).timeout(auditRequestTimeout);
      rows.addAll(page);
      if (page.isEmpty) return rows;
      final cursor = page.last['id'];
      if (cursor == null || cursor == after)
        throw StateError('تعذّر استكمال تحميل السجلات.');
      after = cursor;
    }
  }

  @override
  Future<UnionAuditSnapshot> load(String userId) async {
    await checkAccess(userId);
    final asOf = DateTime.now();
    // Allow-listed server reads only. Never copy union-wide data into SQLite.
    final values = await Future.wait<Object?>([
      _read('members',
          'id,sync_uuid,name,guide,joined_on,membership_status,status_date,is_archived,institution_id,district_id,created_at,updated_at'),
      _read('subscription_payments',
          'id,member_id,member_name,financial_guide,payment_year,payment_month,payment_date,subscription_amount,card_fee,total_amount,payment_method,payment_reference,voided_at,created_at'),
      _read('districts', 'id,name'),
      _read('institutions',
          'id,name,district_id,total_staff,sipes_members,snes_members,other_union_members,non_union_staff'),
      _read('regional_expenses', 'id,amount,expense_date,category,description'),
      _read('fund_opening_overrides', 'id,year,amount,notes'),
      _client.rpc('tam_ledger_inputs', params: {'until_year': asOf.year}),
    ]).timeout(auditRequestTimeout);
    await checkAccess(userId);
    final policy = values.last;
    if (policy is! Map ||
        policy['monthly_rate'] is! num ||
        policy['annual_dues'] is! List ||
        policy['booked_dues'] is! List ||
        policy['rates'] is! List) {
      throw StateError('تعذّر تحميل قواعد الاستحقاق.');
    }
    return UnionAuditSnapshot(
      asOf: asOf,
      members: values[0] as List<AuditRow>,
      payments: values[1] as List<AuditRow>,
      districts: values[2] as List<AuditRow>,
      institutions: values[3] as List<AuditRow>,
      expenses: values[4] as List<AuditRow>,
      openings: values[5] as List<AuditRow>,
      policy: Map<String, dynamic>.from(policy),
    );
  }
}

class UnionAuditTotals {
  const UnionAuditTotals(this.due, this.settled, this.remaining);
  final int due, settled, remaining;
  UnionAuditTotals operator +(UnionAuditTotals other) => UnionAuditTotals(
      due + other.due, settled + other.settled, remaining + other.remaining);
  static const zero = UnionAuditTotals(0, 0, 0);
}

class UnionAuditSnapshot {
  UnionAuditSnapshot({
    required this.asOf,
    required this.members,
    required this.payments,
    required this.districts,
    required this.institutions,
    required this.expenses,
    required this.openings,
    required AuditRow policy,
  }) {
    final paymentRows = [...payments]..sort(_receiptOrder);
    final receipts = <Object?, Map<int, int>>{};
    for (final row in paymentRows) {
      if (row['voided_at'] != null || row['member_id'] == null) continue;
      final payment = SubscriptionPayment.fromMap({
        ...row,
        'id': null,
        'member_id': null,
      });
      if (!countsInSubscriptionLedger(payment, asOf)) continue;
      final amount = ledgerUnits(payment.subscriptionAmount);
      (receipts[row['member_id']] ??= {}).update(
          payment.paymentYear, (n) => n + amount,
          ifAbsent: () => amount);
    }
    final annual = <Object?, Map<int, int>>{};
    for (final row in policy['annual_dues'] as List) {
      (annual[row['member_sync_uuid']] ??= {}).addAll(readAnnualDues([row]));
    }
    final booked = <Object?, Map<int, int>>{};
    for (final row in policy['booked_dues'] as List) {
      (booked[row['member_sync_uuid']] ??= {})
          .addAll(readSubscriptionPeriodAmounts([row]));
    }
    final rates = readSubscriptionPeriodAmounts(policy['rates']);
    for (final row in members) {
      final member = Member.fromMap({
        ...row,
        'id': null,
        'district_id': 0,
        'institution_id': 0,
        'is_archived': row['is_archived'] == true ? 1 : 0,
      });
      if (member.isArchived) continue;
      final ledger = SubscriptionLedger.calculate(
        member: member,
        asOf: asOf,
        rates: rates,
        bookedDues: booked[row['sync_uuid']] ?? const {},
        annualDues: annual[row['sync_uuid']] ?? const {},
        allocations: const {},
        fallbackMonthlyRate: ledgerUnits(policy['monthly_rate']),
        received: 0,
        allocatedAcrossAllPeriods: 0,
        receiptsByYear: receipts[row['id']] ?? const {},
      );
      final totals =
          UnionAuditTotals(ledger.due, ledger.settled, ledger.remaining);
      byMember[row['id']] = totals;
      memberLedgers[row['id']] = ledger;
      byInstitution.update(row['institution_id'], (v) => v + totals,
          ifAbsent: () => totals);
      byDistrict.update(row['district_id'], (v) => v + totals,
          ifAbsent: () => totals);
      total += totals;
    }

    // Read-only explanation of the canonical ledger, not a stored allocation.
    // Validation ties every allocation to the same cloud member ID and due year.
    final remaining = <Object?, Map<int, int>>{};
    for (final entry in memberLedgers.entries) {
      remaining[entry.key] = {
        for (final month in entry.value.months)
          periodKey(month.year, month.month): month.allocated,
      };
    }
    final adjustments = <(Object?, int)>{};
    for (final row in paymentRows) {
      if (isLiveReceipt(row) && ledgerUnits(row['subscription_amount']) < 0) {
        adjustments.add((row['member_id'], _payment(row).paymentYear));
      }
    }
    final monthCursor = <Object?, Map<int, int>>{};
    for (final row in paymentRows) {
      final key = row['member_id'];
      linkedPayments.putIfAbsent(key, () => []).add(row);
      if (row['voided_at'] != null) continue;
      final payment = _payment(row);
      if (!countsInSubscriptionLedger(payment, asOf)) continue;
      final amount = ledgerUnits(payment.subscriptionAmount);
      if (amount <= 0) continue;
      final slots = remaining[key];
      if (slots == null) continue;
      final year = payment.paymentYear;
      if (adjustments.contains((key, year))) continue;
      var credit = amount;
      final allocations = <int, int>{};
      final cursor = monthCursor.putIfAbsent(key, () => {});
      var month = cursor[year] ?? 1;
      while (month <= 12 && credit > 0) {
        final period = periodKey(year, month);
        final available = slots[period] ?? 0;
        final applied = credit.clamp(0, available).toInt();
        if (applied > 0) {
          allocations[period] = applied;
          slots[period] = available - applied;
          credit -= applied;
        }
        if (slots[period] == null || slots[period] == 0) {
          month++;
        }
      }
      cursor[year] = month;
      paymentMatches[row] =
          AuditPaymentMatch(Map.unmodifiable(allocations), credit);
    }
  }

  static SubscriptionPayment _payment(AuditRow row) =>
      SubscriptionPayment.fromMap({...row, 'id': null, 'member_id': null});

  static int _receiptOrder(AuditRow a, AuditRow b) {
    final date = ledgerReceiptDate(_payment(a))
        .compareTo(ledgerReceiptDate(_payment(b)));
    if (date != 0) return date;
    final created = '${a['created_at']}'.compareTo('${b['created_at']}');
    return created != 0 ? created : '${a['id']}'.compareTo('${b['id']}');
  }

  UnionAuditTotals totalsFor(Object? member, int? year) {
    if (year == null) return byMember[member] ?? UnionAuditTotals.zero;
    final months = memberLedgers[member]?.months ?? const <SubscriptionMonth>[];
    return months.where((month) => month.year == year).fold(
          UnionAuditTotals.zero,
          (t, month) =>
              t +
              UnionAuditTotals(month.amount, month.allocated, month.remaining),
        );
  }

  bool isLiveReceipt(AuditRow row) =>
      row['voided_at'] == null &&
      countsInSubscriptionLedger(_payment(row), asOf);

  final memberLedgers = <Object?, SubscriptionLedger>{};
  final linkedPayments = <Object?, List<AuditRow>>{};
  final paymentMatches = Map<AuditRow, AuditPaymentMatch>.identity();

  final DateTime asOf;
  final List<AuditRow> members,
      payments,
      districts,
      institutions,
      expenses,
      openings;
  final byMember = <Object?, UnionAuditTotals>{};
  final byInstitution = <Object?, UnionAuditTotals>{};
  final byDistrict = <Object?, UnionAuditTotals>{};
  UnionAuditTotals total = UnionAuditTotals.zero;
}

class AuditPaymentMatch {
  const AuditPaymentMatch(this.byPeriod, this.unallocated);
  final Map<int, int> byPeriod;
  final int unallocated;
  int get applied => byPeriod.values.fold(0, (a, b) => a + b);
}
