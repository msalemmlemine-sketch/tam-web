import 'supabase_service.dart';
import 'cloud_config.dart';
import 'permission_service.dart';
import '../models/app_role.dart';
import '../models/member.dart';
import '../models/subscription_payment.dart';
import 'subscription_ledger.dart';

class InstitutionRepService {
  Future<Map<String, String>> assignments() async {
    PermissionService.require(Permission.manageSettings);
    if (!CloudConfig.enabled || SupabaseService.session == null)
      throw StateError('يلزم اتصال سحابي نشط');
    final result = await SupabaseService.client.rpc(
      'list_institution_representatives',
    ) as List;
    return {
      for (final row in result)
        row['account_id'] as String:
            '${row['scope_kind'] == 'district' ? 'ممثل المقاطعة' : 'ممثل المؤسسة'}: ${row['institution_name']}',
    };
  }

  Future<void> assign(
    String accountId,
    bool enabled, {
    String scope = "institution",
  }) async {
    PermissionService.require(Permission.manageSettings);
    if (!CloudConfig.enabled || SupabaseService.session == null) {
      throw StateError('يلزم الاتصال بالسحابة');
    }
    await SupabaseService.client.rpc(
      'set_institution_representative',
      params: {
        'target_account': accountId,
        'enabled': enabled,
        'requested_scope': scope,
      },
    );
  }

  Future<InstitutionRepSnapshot?> snapshot() async {
    if (PermissionService.role != AppRole.member ||
        PermissionService.currentUser?.isActive != true ||
        !CloudConfig.enabled ||
        SupabaseService.session == null) return null;
    final result = await SupabaseService.client.rpc('my_institution_snapshot');
    if (result == null) return null;
    return InstitutionRepSnapshot.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
  }
}

class InstitutionRepSnapshot {
  final String institution;
  final String scope;
  final DateTime asOf;
  final int monthlyRate;
  final List<InstitutionRepMember> members;
  const InstitutionRepSnapshot(
    this.institution,
    this.asOf,
    this.monthlyRate,
    this.members, {
    this.scope = "institution",
  });

  factory InstitutionRepSnapshot.fromJson(Map<String, dynamic> data) {
    final date = DateTime.parse(data['as_of'] as String);
    final rate = ledgerUnits(data['monthly_rate'] as num);
    final rates = readSubscriptionPeriodAmounts(data['rates']);
    final list = (data['members'] as List).map((raw) {
      final row = Map<String, dynamic>.from(raw as Map);
      final member = Member(
        districtId: 0,
        institutionId: 0,
        name: row['name'] as String,
        joinedOn: row['joined_on'] as String?,
        membershipStatus: row['membership_status'] as String,
        statusDate: row['status_date'] as String?,
        createdAt: '',
        updatedAt: '',
      );
      final payments = (row['payments'] as List)
          .map(
            (p) => SubscriptionPayment(
              paymentYear: (p['payment_year'] as num).toInt(),
              paymentMonth: (p['payment_month'] as num?)?.toInt(),
              paymentDate: p['payment_date'] as String?,
              createdAt: p['created_at'] as String,
              subscriptionAmount: (p['subscription_amount'] as num).toDouble(),
              cardFee: (p['card_fee'] as num).toDouble(),
              totalAmount: (p['total_amount'] as num).toDouble(),
              directToExecutive: p['direct_to_executive'] == true,
            ),
          )
          .where((p) => countsInSubscriptionLedger(p, date))
          .toList();
      final byYear = <int, int>{};
      for (final p in payments) {
        byYear.update(
          p.paymentYear,
          (n) => n + ledgerUnits(p.subscriptionAmount),
          ifAbsent: () => ledgerUnits(p.subscriptionAmount),
        );
      }
      final ledger = SubscriptionLedger.calculate(
        member: member,
        asOf: date,
        rates: rates,
        bookedDues: readSubscriptionPeriodAmounts(row['booked_dues']),
        annualDues: readAnnualDues(row['annual_dues']),
        allocations: {},
        fallbackMonthlyRate: rate,
        received: 0,
        allocatedAcrossAllPeriods: 0,
        receiptsByYear: byYear,
      );
      return InstitutionRepMember(
        member.name,
        member.membershipStatus,
        ledger,
        payments,
        institutionName: row["institution_name"] as String? ?? "",
      );
    }).toList();
    return InstitutionRepSnapshot(
      data['institution'] as String,
      date,
      rate,
      list,
      scope: data["scope"] as String? ?? "institution",
    );
  }
}

class InstitutionRepMember {
  final String name;
  final String institutionName;
  final String status;
  final SubscriptionLedger ledger;
  final List<SubscriptionPayment> payments;
  const InstitutionRepMember(
    this.name,
    this.status,
    this.ledger,
    this.payments, {
    this.institutionName = "",
  });
}
