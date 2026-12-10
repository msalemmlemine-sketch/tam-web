import '../core/database/app_database.dart';
import '../models/app_role.dart';
import '../models/member.dart';
import '../models/subscription_payment.dart';
import 'permission_service.dart';
import 'report_service.dart';

class PaymentReceipt {
  const PaymentReceipt({
    required this.payment,
    required this.receiptNumber,
    required this.memberName,
    required this.balanceAsOf,
    required this.remainingDebt,
    this.pendingSync = false,
  });

  final SubscriptionPayment payment;
  final String receiptNumber;
  final String memberName;
  final DateTime balanceAsOf;
  // A null balance is unknown, never zero.
  final int? remainingDebt;
  final bool pendingSync;

  static String displayDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String get dateLabel => displayDate(balanceAsOf);

  static String amount(num value) {
    return '${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2)} أوقية';
  }

  String get debtMessage => remainingDebt == null
      ? 'المتبقي غير متاح: الدفعة غير مرتبطة بسجل منتسب محلي.'
      : remainingDebt == 0
          ? 'لا يوجد دين متبقٍّ بحسب السجل الحالي.'
          : 'المتبقي من دين الاشتراكات: ${amount(remainingDebt!)}.';

  String get fileName {
    final safe = receiptNumber.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '');
    return 'TAM-payment-${safe.isEmpty ? payment.id : safe}.pdf';
  }
}

class PaymentReceiptService {
  PaymentReceiptService({ReportService? reports})
      : _reports = reports ?? ReportService();

  final ReportService _reports;

  bool _canView(int? memberId) {
    final user = PermissionService.currentUser;
    return user != null &&
        user.isActive &&
        (PermissionService.can(Permission.viewReports) ||
            (memberId != null && user.memberId == memberId));
  }

  /// Reads the canonical local row; screen data can become stale during sync.
  /// This method does not create, alter, or share a payment.
  Future<PaymentReceipt> load(int paymentId, {DateTime? asOf}) async {
    if (PermissionService.currentUser?.isActive != true) {
      throw StateError('يلزم تسجيل الدخول لعرض الوصل.');
    }
    final db = await AppDatabase.instance.database;
    final rows = await db.query('subscription_payments',
        where: 'id=? AND voided_at IS NULL', whereArgs: [paymentId], limit: 1);
    if (rows.isEmpty) throw StateError('الدفعة ملغاة أو غير متاحة.');
    final row = rows.single;
    final payment = SubscriptionPayment.fromMap(row);
    if (!_canView(payment.memberId)) {
      throw StateError('لا تملك صلاحية الوصول إلى هذا الوصل.');
    }
    final reference = asOf ?? DateTime.now();
    Member? member;
    if (payment.memberId case final memberId?) {
      final matches = await db.query('members',
          where: 'id=?', whereArgs: [memberId], limit: 1);
      if (matches.isNotEmpty) member = Member.fromMap(matches.single);
    }
    final remaining = member == null
        ? null
        : (await _reports.ledgerForMember(member, referenceDate: reference))
            .remaining;

    // Reject an edit/void that landed while the summary was being read.
    final current = await db.query('subscription_payments',
        columns: ['updated_at', 'member_id'],
        where: 'id=? AND voided_at IS NULL',
        whereArgs: [paymentId],
        limit: 1);
    if (current.isEmpty ||
        current.single['updated_at'] != row['updated_at'] ||
        current.single['member_id'] != row['member_id'] ||
        !_canView(payment.memberId)) {
      throw StateError('تغيّرت الدفعة أو الصلاحية. أعد فتح الوصل.');
    }
    final pending = await db.query('sync_outbox',
        columns: ['id'],
        where:
            "table_name = 'subscription_payments' AND local_row_id = ? AND synced_at IS NULL",
        whereArgs: [paymentId],
        limit: 1);
    final name = member?.name ?? payment.memberName;
    final ref = (row['sync_uuid'] as String?)?.trim();
    return PaymentReceipt(
      payment: payment,
      receiptNumber: ref != null && ref.isNotEmpty ? ref : 'LOCAL-$paymentId',
      memberName: name != null && name.trim().isNotEmpty ? name : 'غير محدد',
      balanceAsOf: reference,
      remainingDebt: remaining,
      pendingSync: pending.isNotEmpty,
    );
  }
}
