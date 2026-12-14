import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/screens/reports/union_audit_screen.dart';
import 'package:tam_mobile/services/permission_service.dart';
import 'package:tam_mobile/services/union_audit_service.dart';
import 'package:tam_mobile/services/union_audit_pdf.dart';

const _account = AppUser(
  id: 8,
  username: 'test-auditor',
  passwordHash: '',
  passwordSalt: '',
  displayName: 'حساب اختبار',
  role: AppRole.auditor,
  isActive: true,
  cloudUserId: 'fixture-auditor',
  mustChangePassword: false,
  failedAttempts: 0,
);

UnionAuditSnapshot fixture() => UnionAuditSnapshot(
      asOf: DateTime(2027, 1, 21),
      members: [
        {
          'id': 'member-1',
          'sync_uuid': 'sync-1',
          'name': 'منتسب تجريبي',
          'district_id': 'district-1',
          'institution_id': 'school-1',
          'created_at': '2026-03-01',
          'updated_at': '2026-03-01',
        },
      ],
      payments: [
        for (final (year, date, paid, voided) in [
          (2025, '2025-11-01', 900, null),
          (2026, '2027-01-08', 1200, null),
          (2026, '2026-11-01', 500, '2026-12-01'),
          (2027, '2027-01-14', 50, null),
          (2027, '2027-02-01', 100, null),
        ])
          {
            'member_id': 'member-1',
            'payment_year': year,
            'payment_date': date,
            'created_at': date,
            'subscription_amount': paid,
            'voided_at': voided,
          },
      ],
      districts: [
        {'id': 'district-1', 'name': 'المقاطعة التجريبية'}
      ],
      institutions: [
        {
          'id': 'school-1',
          'name': 'المؤسسة التجريبية',
          'district_id': 'district-1'
        }
      ],
      expenses: [],
      openings: [],
      policy: {
        'monthly_rate': 100,
        'rates': [],
        'booked_dues': [],
        'annual_dues': [
          {'member_sync_uuid': 'sync-1', 'due_year': 2026, 'amount': 2400}
        ],
      },
    );

class DemoAuditService implements UnionAuditReader {
  bool allowed = true;
  @override
  Future<void> checkAccess(String userId) async {
    if (!allowed || userId != _account.cloudUserId) throw StateError('Revoked');
  }

  @override
  Future<UnionAuditSnapshot> load(String userId) async {
    await checkAccess(userId);
    return fixture();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => PermissionService.currentUser = null);

  test('only an explicitly flagged cloud member gets the auditor role', () {
    expect(AppRoleX.fromCloudProfile({'role': 'auditor'}), AppRole.member);
    expect(AppRoleX.fromCloudProfile({'role': 'unrecognized'}), AppRole.member);
    expect(AppRoleX.fromCloudProfile({'role': 'admin'}), AppRole.administrator);
    expect(AppRoleX.fromCloudProfile({'role': 'member'}), AppRole.member);
    expect(
        AppRoleX.fromCloudProfile({'role': 'member', 'is_union_auditor': true}),
        AppRole.auditor);
    expect(
        Permission.values.where((p) => RolePermissions.can(AppRole.auditor, p)),
        [Permission.viewReports, Permission.viewAnalytics]);
  });

  test(
      'annual dues, historical receipts and later payments are correctly separated',
      () {
    final data = fixture();
    expect(data.total.due, 2500);
    expect(data.total.settled, 1250);
    expect(data.total.remaining, 1250);
    expect(data.byInstitution['school-1']?.remaining, 1250);
    expect(data.byDistrict['district-1']?.remaining, 1250);
    expect(data.payments, hasLength(5));
    expect(data.totalsFor('member-1', 2026).remaining, 1200);
    expect(data.totalsFor('member-1', 2027).remaining, 50);
    expect(data.paymentMatches[data.payments[1]]!.byPeriod, {202601: 1200});
    expect(data.paymentMatches[data.payments[3]]!.applied, 50);
    expect(data.paymentMatches[data.payments[0]], isNull);
    expect(data.paymentMatches[data.payments[2]], isNull);
    expect(data.paymentMatches[data.payments[4]], isNull);
  });

  testWidgets(
      'auditor sees records without write buttons; failed recheck removes all private records',
      (tester) async {
    PermissionService.currentUser = _account;
    final service = DemoAuditService();
    await tester
        .pumpWidget(MaterialApp(home: UnionAuditScreen(service: service)));
    await tester.pumpAndSettle();
    expect(find.text('لوحة المراقب العام'), findsOneWidget);
    expect(find.textContaining('المستحق: 2,500'), findsWidgets);
    await tester.tap(find.text('التقارير').last);
    await tester.pumpAndSettle();
    final name = find.text('منتسب تجريبي');
    await tester.scrollUntilVisible(name, 100, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(name);
    await tester.tap(name);
    await tester.pumpAndSettle();
    expect(find.text('تفصيل المستحقات'), findsOneWidget);
    expect(find.byTooltip('حذف'), findsNothing);
    expect(find.byTooltip('إضافة'), findsNothing);
    service.allowed = false;
    await tester.pump(const Duration(minutes: 2));
    await tester.pumpAndSettle();
    expect(find.text('منتسب تجريبي'), findsNothing);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test(
      'joins only by the cloud ID, handles late joining, and excludes card fees',
      () {
    final source = fixture();
    final data = UnionAuditSnapshot(
      asOf: DateTime(2026, 12, 14),
      members: [
        {...source.members.single, 'joined_on': '2026-10-14'},
      ],
      payments: [
        {
          ...source.payments[1],
          'payment_date': '2026-12-01',
          'subscription_amount': 300,
          'card_fee': 100
        },
        {
          ...source.payments[1],
          'member_id': 'different-id',
          'member_name': 'منتسب تجريبي',
          'payment_date': '2026-12-02'
        },
      ],
      districts: source.districts,
      institutions: source.institutions,
      expenses: [],
      openings: [],
      policy: {
        'monthly_rate': 100,
        'rates': [],
        'booked_dues': [],
        'annual_dues': []
      },
    );
    final match = data.paymentMatches[data.payments.first]!;
    expect(data.total.due, 200);
    expect(data.total.settled, 200);
    expect(match.byPeriod, {202611: 100, 202612: 100});
    expect(match.unallocated, 100);
    expect(data.paymentMatches[data.payments.last], isNull);
  });

  test('generates a multipage Arabic PDF from a scoped fixture', () async {
    final bytes = await buildUnionAuditPdf(
      title: 'كشف المتأخرات',
      filters: 'المؤسسة التجريبية',
      asOf: '2026-12-14',
      rows: List.generate(
          90, (i) => ('منتسب $i', 'مسدّد: 250\nمتبقٍّ: 150 أوقية')),
    ).timeout(const Duration(seconds: 20));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(5000));
  });
}
