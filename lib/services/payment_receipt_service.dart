import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../core/database/app_database.dart';
import '../models/app_role.dart';
import '../models/member.dart';
import '../models/subscription_payment.dart';
import 'permission_service.dart';
import 'cloud_config.dart';
import 'supabase_service.dart';
import 'report_service.dart';

class PaymentReceipt {
  const PaymentReceipt({
    required this.payment,
    required this.receiptNumber,
    required this.memberName,
    required this.balanceAsOf,
    required this.remainingDebt,
    this.provisional = false,
    this.collectionPhone,
  });

  final SubscriptionPayment payment;
  final String receiptNumber;
  final String memberName;
  final DateTime balanceAsOf;
  // A null balance is unknown, never zero.
  final int? remainingDebt;
  final bool provisional;
  final String? collectionPhone;

  static String displayDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String get dateLabel => displayDate(balanceAsOf);

  static String amount(num value) {
    return '${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2)} أوقية';
  }

  String get debtMessage => remainingDebt == null
      ? 'المتبقي غير متاح: لم يُثبّت مبلغ المتبقي لهذه الدفعة.'
      : remainingDebt == 0
          ? 'لا يوجد دين متبقٍّ وقت إصدار الوصل.'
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
  Future<PaymentReceipt> load(
    int paymentId, {
    DateTime? asOf,
    bool issue = false,
  }) async {
    if (PermissionService.currentUser?.isActive != true) {
      throw StateError('يلزم تسجيل الدخول لعرض الوصل.');
    }
    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      'subscription_payments',
      where: 'id=? AND voided_at IS NULL',
      whereArgs: [paymentId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الدفعة ملغاة أو غير متاحة.');
    final row = rows.single;
    final payment = SubscriptionPayment.fromMap(row);
    if (!_canView(payment.memberId)) {
      throw StateError('لا تملك صلاحية الوصول إلى هذا الوصل.');
    }
    final reference = asOf ?? DateTime.now();
    Member? member;
    if (payment.memberId case final memberId?) {
      final matches = await db.query(
        'members',
        where: 'id=?',
        whereArgs: [memberId],
        limit: 1,
      );
      if (matches.isNotEmpty) member = Member.fromMap(matches.single);
    }
    final remaining = member == null
        ? null
        : (await _reports.ledgerForMember(
            member,
            referenceDate: reference,
          ))
            .remaining;

    // Reject an edit/void that landed while the summary was being read.
    final current = await db.query(
      'subscription_payments',
      columns: ['updated_at', 'member_id'],
      where: 'id=? AND voided_at IS NULL',
      whereArgs: [paymentId],
      limit: 1,
    );
    if (current.isEmpty ||
        current.single['updated_at'] != row['updated_at'] ||
        current.single['member_id'] != row['member_id'] ||
        !_canView(payment.memberId)) {
      throw StateError('تغيّرت الدفعة أو الصلاحية. أعد فتح الوصل.');
    }
    final name = member?.name ?? payment.memberName;
    final ref = (row['sync_uuid'] as String?)?.trim();
    final key = ref != null && ref.isNotEmpty ? ref : 'LOCAL-$paymentId';
    final canIssue = PermissionService.can(Permission.addPayments);
    final saved = await db.query(
      'payment_receipt_snapshots',
      where: 'payment_key=?',
      whereArgs: [key],
      limit: 1,
    );
    Map<String, Object?>? frozen = saved.firstOrNull;

    bool remoteVerified = false;
    String? collectionPhone;
    final pending = CloudConfig.enabled &&
        (await db.query('sync_outbox',
                columns: ['id'],
                where:
                    "table_name = 'subscription_payments' AND local_row_id = ? AND synced_at IS NULL",
                whereArgs: [paymentId],
                limit: 1))
            .isNotEmpty;
    if (CloudConfig.enabled && !pending && !key.startsWith('LOCAL-')) {
      try {
        final remote = await SupabaseService.client.rpc(
          'payment_receipt_snapshot',
          params: {
            'payment_key_input': key,
            'issue_input': issue && canIssue,
            'debt_input': remaining,
            'name_input': name,
          },
        );
        if (remote is Map) {
          collectionPhone = remote['collection_phone'] as String?;
          frozen = {
            'payment_key': key,
            'issued_at': remote['issued_at'] as String,
            'remaining_debt': (remote['remaining_debt'] as num?)?.toInt(),
            'member_name': remote['member_name'] as String,
            'confirmed': 1,
          };
          remoteVerified = true;
          await db.insert(
            'payment_receipt_snapshots',
            frozen,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          frozen = null;
        }
      } on PostgrestException catch (error) {
        if (error.code == '42501') {
          throw StateError('الوصل غير متاح أو لم تصل الدفعة إلى الخادم بعد.');
        }
      } catch (_) {
        // A remote error cannot make a previously cached document official.
        // The cached values can still be previewed offline, as provisional.
      }
    } else if (!CloudConfig.enabled && issue && canIssue) {
      frozen = await db.transaction((txn) async {
        final valid = await txn.query(
          'subscription_payments',
          columns: ['updated_at'],
          where: 'id=? AND voided_at IS NULL',
          whereArgs: [paymentId],
          limit: 1,
        );
        if (valid.isEmpty ||
            valid.single['updated_at'] != row['updated_at'] ||
            !_canView(payment.memberId)) {
          throw StateError('تغيّرت الدفعة قبل إصدار الوصل.');
        }
        final candidate = <String, Object?>{
          'payment_key': key,
          'issued_at':
              DateTime.utc(reference.year, reference.month, reference.day)
                  .toIso8601String(),
          'remaining_debt': remaining,
          'member_name': name?.trim().isNotEmpty == true ? name : 'غير محدد',
          'confirmed': 1,
        };
        await txn.insert(
          'payment_receipt_snapshots',
          candidate,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        return (await txn.query(
          'payment_receipt_snapshots',
          where: 'payment_key=?',
          whereArgs: [key],
          limit: 1,
        ))
            .single;
      });
    }
    final after = await db.query(
      'subscription_payments',
      columns: ['updated_at', 'member_id'],
      where: 'id=? AND voided_at IS NULL',
      whereArgs: [paymentId],
      limit: 1,
    );
    if (after.isEmpty ||
        after.single['updated_at'] != row['updated_at'] ||
        after.single['member_id'] != row['member_id'] ||
        !_canView(payment.memberId)) {
      throw StateError('تغيّرت الدفعة أو الصلاحية. أعد فتح الوصل.');
    }
    return PaymentReceipt(
      payment: payment,
      receiptNumber: key,
      memberName: frozen?['member_name'] as String? ??
          (name != null && name.trim().isNotEmpty ? name : 'غير محدد'),
      balanceAsOf: frozen == null
          ? reference
          : (DateTime.tryParse(frozen['issued_at'] as String)?.toUtc() ??
              reference),
      remainingDebt:
          frozen == null ? remaining : frozen['remaining_debt'] as int?,
      collectionPhone: collectionPhone,
      provisional: !remoteVerified && (CloudConfig.enabled || frozen == null),
    );
  }
}
