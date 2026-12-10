import 'dart:math' as math;

import '../models/app_role.dart';
import 'cloud_config.dart';
import 'member_payment_history.dart';
import 'permission_service.dart';
import 'subscription_calculator.dart';
import 'supabase_service.dart';

/// No client-supplied school ID: the database chooses the authenticated scope.
class RepresentativeOverviewService {
  Future<RepresentativeOverview?> load() async {
    final user = PermissionService.currentUser;
    final accountId = user?.cloudUserId;
    if (!CloudConfig.enabled ||
        accountId == null ||
        user?.isActive != true ||
        user?.role != AppRole.member ||
        SupabaseService.user?.id != accountId) {
      return null;
    }
    final response =
        await SupabaseService.client.rpc('my_institution_snapshot');
    if (SupabaseService.user?.id != accountId ||
        PermissionService.currentUser?.cloudUserId != accountId ||
        response == null) return null;
    return RepresentativeOverview.fromJson(
        Map<String, dynamic>.from(response as Map));
  }
}

class RepresentativeOverview {
  final String name;
  final String scope;
  final DateTime asOf;
  final int monthlyRate;
  final List<RepresentativeMember> members;

  const RepresentativeOverview(
      this.name, this.scope, this.asOf, this.monthlyRate, this.members);

  // The current scoped RPC does not expose member IDs. Never guess
  // which report to export when two people share a name in one institution.
  RepresentativeMember? matchForExport(RepresentativeMember selection) {
    final matching = members.where((candidate) =>
        candidate.name == selection.name &&
        candidate.institution == selection.institution);
    if (matching.length != 1) return null;
    final candidate = matching.single;
    if (candidate.due != selection.due ||
        candidate.paid != selection.paid ||
        candidate.remaining != selection.remaining) {
      return null;
    }
    List<String> paymentKeys(RepresentativeMember row) => row.payments
        .map((p) => '${p.year}|${p.amount}|${p.date ?? ''}')
        .toList()
      ..sort();
    final before = paymentKeys(selection);
    final after = paymentKeys(candidate);
    if (before.length != after.length) return null;
    for (var i = 0; i < before.length; i++) {
      if (before[i] != after[i]) return null;
    }
    return candidate;
  }

  factory RepresentativeOverview.fromJson(Map<String, dynamic> data) {
    const floor = MemberPaymentHistory.firstAccountingYear;
    final asOf = DateTime.parse(data['as_of'] as String);
    final rate = MoneyUtils.toMinorUnits(data['monthly_rate'] as num);
    final scope = data['scope'] as String;
    if (scope != 'institution' && scope != 'district') {
      throw const FormatException('Unknown representative scope');
    }
    final members = (data['members'] as List).map((entry) {
      final row = Map<String, dynamic>.from(entry as Map);
      final baseline = DateTime(floor, 1, 1);
      final joined = DateTime.tryParse(row['joined_on'] as String? ?? '');
      final start = joined == null || !joined.isAfter(baseline)
          ? baseline
          : DateTime(joined.year, joined.month + 1);
      final stopped = DateTime.tryParse(row['status_date'] as String? ?? '');
      final end = row['membership_status'] != 'active' &&
              stopped != null &&
              stopped.isBefore(asOf)
          ? stopped
          : asOf;
      final byYear = <int, int>{};
      final payments = <RepresentativePayment>[];
      for (final item in row['payments'] as List) {
        final year = (item['payment_year'] as num).toInt();
        final date = item['payment_date'] as String?;
        final receipt = DateTime.tryParse(date ?? '');
        if (year < floor ||
            year > asOf.year ||
            (receipt != null &&
                DateTime(receipt.year, receipt.month, receipt.day)
                    .isAfter(asOf))) continue;
        final paid =
            MoneyUtils.toMinorUnits(item['subscription_amount'] as num);
        byYear.update(year, (old) => old + paid, ifAbsent: () => paid);
        payments.add(RepresentativePayment(year, date, paid));
      }
      final dues = <int, int>{};
      for (var month = start;
          !month.isAfter(end);
          month = DateTime(month.year, month.month + 1)) {
        dues.update(month.year, (total) => total + rate, ifAbsent: () => rate);
      }
      final remaining = dues.entries.fold<int>(
          0, (sum, e) => sum + math.max(0, e.value - (byYear[e.key] ?? 0)));
      return RepresentativeMember(
        row['name'] as String,
        row['institution_name'] as String? ?? '',
        dues.values.fold<int>(0, (sum, n) => sum + n),
        byYear.values.fold<int>(0, (sum, n) => sum + n),
        remaining,
        List.unmodifiable(payments),
      );
    }).toList();
    return RepresentativeOverview(
      data['institution'] as String,
      scope,
      asOf,
      rate,
      List.unmodifiable(members),
    );
  }
}

class RepresentativeMember {
  final String name;
  final String institution;
  final int due, paid, remaining;
  final List<RepresentativePayment> payments;
  const RepresentativeMember(this.name, this.institution, this.due, this.paid,
      this.remaining, this.payments);
}

class RepresentativePayment {
  final int year, amount;
  final String? date;
  const RepresentativePayment(this.year, this.date, this.amount);
}
