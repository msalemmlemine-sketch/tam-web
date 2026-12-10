import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/models/subscription_payment.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/repositories/subscription_repository.dart';
import 'package:tam_mobile/screens/subscriptions/subscriptions_screen.dart';
import 'package:tam_mobile/services/permission_service.dart';

Member member(int id, String name) => Member(
      id: id,
      name: name,
      districtId: 1,
      institutionId: 1,
      guide: '001$id',
      cardNo: 'A$id',
      createdAt: '2026-01-01',
      updatedAt: '2026-01-01',
    );

const staff = AppUser(
  id: 1,
  username: 'finance',
  passwordHash: '',
  passwordSalt: '',
  displayName: 'Finance fixture',
  role: AppRole.financeSecretary,
  mustChangePassword: false,
  failedAttempts: 0,
);

class _RecordingRepository extends SubscriptionRepository {
  SubscriptionPayment? recorded;

  @override
  Future<int> recordPayment(SubscriptionPayment payment) async {
    recorded = payment;
    return 42;
  }
}

void main() {
  tearDown(() => PermissionService.currentUser = null);

  testWidgets('payment entry is not visible without the payment role',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PaymentEntryScreen()));
    expect(find.text('لا تملك صلاحية حفظ الدفعات.'), findsOneWidget);
    expect(find.byKey(const ValueKey('payer-search')), findsNothing);
  });

  testWidgets(
      'changing or clearing the payer query invalidates an old selection',
      (tester) async {
    PermissionService.currentUser = staff;
    await tester.pumpWidget(MaterialApp(
      home: PaymentEntryScreen(
          memberLookup: (_) async => [member(7, 'سيدي أحمد')]),
    ));
    final field = find.byKey(const ValueKey('payer-search'));
    await tester.enterText(field, 'سيدي');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('سيدي أحمد'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.enterText(field, 'ش');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNothing);
    final save = find.text('حفظ الدفعة');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('اختر المنتسب من نتائج البحث أولًا.'), findsOneWidget);
  });

  testWidgets('stale member search results cannot replace the latest query',
      (tester) async {
    PermissionService.currentUser = staff;
    final older = Completer<List<Member>>();
    final newer = Completer<List<Member>>();
    await tester.pumpWidget(MaterialApp(
      home: PaymentEntryScreen(
          memberLookup: (query) =>
              query == 'سيدي' ? older.future : newer.future),
    ));
    final field = find.byKey(const ValueKey('payer-search'));
    await tester.enterText(field, 'سيدي');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(field, 'باب');
    await tester.pump(const Duration(milliseconds: 250));
    newer.complete([member(8, 'باب محمد')]);
    await tester.pumpAndSettle();
    older.complete([member(7, 'سيدي أحمد')]);
    await tester.pumpAndSettle();
    expect(find.text('باب محمد'), findsOneWidget);
    expect(find.text('سيدي أحمد'), findsNothing);
  });

  testWidgets('Arabic numeric input is accepted only on explicit save',
      (tester) async {
    PermissionService.currentUser = staff;
    final repo = _RecordingRepository();
    SavedPayment? saved;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      saved = await Navigator.of(context)
                          .push<SavedPayment>(MaterialPageRoute(
                        builder: (_) => PaymentEntryScreen(
                          initialYear: 2025,
                          memberLookup: (_) async => [member(7, 'سيدي أحمد')],
                          paymentRepository: repo,
                        ),
                      ));
                    },
                    child: const Text('اختبار التسجيل'),
                  ),
                ))));
    await tester.tap(find.text('اختبار التسجيل'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('payer-search')), 'سيدي');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('سيدي أحمد'));
    await tester.pumpAndSettle();
    final amount =
        find.widgetWithText(TextFormField, 'قيمة الاشتراك المدفوعة (أوقية) *');
    await tester.enterText(amount, '١٢٥٫٥٠');
    await tester.pumpAndSettle();
    expect(repo.recorded, isNull);
    final submit = find.text('حفظ الدفعة');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(repo.recorded?.memberId, 7);
    expect(repo.recorded?.subscriptionAmount, 125.5);
    expect(saved?.year, 2025);
    expect(saved?.id, 42);
  });

  testWidgets(
      'receipt row identifies payer, actual date, precise amount and transfer reference',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: PaymentOperationTile(
      payment: SubscriptionPayment(
        id: 50,
        memberName: 'قابض الاختبار',
        paymentDate: '2026-12-07',
        paymentYear: 2025,
        totalAmount: 50.5,
        financialGuide: '0008',
        paymentReference: 'REF-001',
        createdAt: '2026-12-07',
      ),
    ))));
    expect(find.text('قابض الاختبار'), findsOneWidget);
    expect(find.textContaining('50.50 أوقية'), findsOneWidget);
    expect(find.textContaining('2026-12-07'), findsOneWidget);
    expect(find.textContaining('REF-001'), findsOneWidget);
    expect(find.byTooltip('وصل دفع PDF'), findsOneWidget);
  });
  testWidgets('Arabic payer stays on the right on a narrow large-text phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const payer = 'اسم منتسب طويل لاختبار التفاف الاسم';
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(2),
        ),
        child: child!,
      ),
      home: const Scaffold(
        body: PaymentOperationTile(
          payment: SubscriptionPayment(
            id: 42,
            memberName: payer,
            paymentYear: 2026,
            paymentDate: '2026-12-07',
            totalAmount: 500,
            paymentReference: 'REF-TEST-123',
            createdAt: '2026-12-07',
          ),
          menu: Icon(Icons.more_vert),
        ),
      ),
    ));
    final name = find.text(payer);
    final receipt = find.byTooltip('وصل دفع PDF');
    expect(tester.widget<Text>(name).textAlign, TextAlign.right);
    expect(tester.getTopLeft(name).dx,
        greaterThan(tester.getTopRight(receipt).dx));
    expect(tester.takeException(), isNull);
  });
}
