import '../models/app_role.dart';
import '../models/member.dart';
import 'cloud_config.dart';
import 'member_payment_history.dart';
import 'permission_service.dart';
import 'subscription_ledger.dart';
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
    final response = await SupabaseService.client.rpc(
      'my_institution_snapshot',
    );
    if (SupabaseService.user?.id != accountId ||
        PermissionService.currentUser?.cloudUserId != accountId ||
        response == null) return null;
    return RepresentativeOverview.fromJson(
      Map<String, dynamic>.from(response as Map),
    );
  }
}

class RepresentativeOverview {
  final String name;
  final String scope;
  final DateTime asOf;
  final int monthlyRate;
  final List<RepresentativeMember> members;
  final String? collectionPhone;

  const RepresentativeOverview(
      this.name, this.scope, this.asOf, this.monthlyRate, this.members,
      {this.collectionPhone});

  // The current scoped RPC does not expose member IDs. Never guess
  // which report to export when two people share a name in one institution.
  RepresentativeMember? matchForExport(RepresentativeMember selection) {
    final matching = members.where(
      (candidate) =>
          candidate.name == selection.name &&
          candidate.institution == selection.institution,
    );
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
    final rate = ledgerUnits(data['monthly_rate']);
    final rates = readSubscriptionPeriodAmounts(data['rates']);
    final scope = data['scope'] as String;
    if (scope != 'institution' && scope != 'district') {
      throw const FormatException('Unknown representative scope');
    }
    final members = (data['members'] as List).map((entry) {
      final row = Map<String, dynamic>.from(entry as Map);
      final member = Member(
        districtId: 0,
        institutionId: 0,
        name: row['name'] as String,
        joinedOn: row['joined_on'] as String?,
        membershipStatus: row['membership_status'] as String? ?? 'active',
        statusDate: row['status_date'] as String?,
        createdAt: '',
        updatedAt: '',
      );
      final byYear = <int, int>{};
      final payments = <RepresentativePayment>[];
      for (final item in row['payments'] as List) {
        final year = (item['payment_year'] as num).toInt();
        final date = item['payment_date'] as String?;
        final receipt = DateTime.tryParse(date ?? '');
        final month = (item['payment_month'] as num?)?.toInt();
        final actualOrKnown = receipt ??
            (month != null && month >= 1 && month <= 12
                ? DateTime(year, month + 1, 0)
                : DateTime.tryParse(item['created_at'] as String? ?? ''));
        if (year < floor ||
            year > asOf.year ||
            (actualOrKnown != null &&
                calendarDay(actualOrKnown).isAfter(calendarDay(asOf)))) {
          continue;
        }
        final paid = ledgerUnits(item['subscription_amount']);
        byYear.update(year, (old) => old + paid, ifAbsent: () => paid);
        payments.add(RepresentativePayment(year, date, paid));
      }
      final ledger = SubscriptionLedger.calculate(
        member: member,
        asOf: asOf,
        rates: rates,
        bookedDues: readSubscriptionPeriodAmounts(row['booked_dues']),
        annualDues: readAnnualDues(row['annual_dues']),
        allocations: const {},
        fallbackMonthlyRate: rate,
        received: 0,
        allocatedAcrossAllPeriods: 0,
        receiptsByYear: byYear,
      );
      return RepresentativeMember(
        member.name,
        row['institution_name'] as String? ?? '',
        ledger.due,
        ledger.received,
        ledger.remaining,
        List.unmodifiable(payments),
      );
    }).toList();
    return RepresentativeOverview(
      data['institution'] as String,
      scope,
      asOf,
      rate,
      List.unmodifiable(members),
      collectionPhone: data['collection_phone'] as String?,
    );
  }
}

class RepresentativeMember {
  final String name;
  final String institution;
  final int due, paid, remaining;
  final List<RepresentativePayment> payments;
  const RepresentativeMember(
    this.name,
    this.institution,
    this.due,
    this.paid,
    this.remaining,
    this.payments,
  );
}

class RepresentativePayment {
  final int year, amount;
  final String? date;
  const RepresentativePayment(this.year, this.date, this.amount);
}
