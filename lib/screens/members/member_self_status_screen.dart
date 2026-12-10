import 'package:flutter/material.dart';

import '../../models/institution.dart';
import '../../models/member.dart';
import '../../models/subscription_payment.dart';
import '../../repositories/institution_repository.dart';
import '../../repositories/member_repository.dart';
import '../../repositories/subscription_repository.dart';
import '../../services/auth_service.dart';
import '../../services/member_payment_history.dart';
import '../../services/representative_overview.dart';
import 'representative_overview_screen.dart';
import '../../services/permission_service.dart';
import '../../services/subscription_calculator.dart';
import '../auth/change_password_screen.dart';
import '../auth_gate.dart';

/// شاشة "وضعيتي المالية" — الحساب الذاتي للمنتسب. للقراءة فقط.
/// الحساب: بداية الاشتراك ثابتة 1-1-2026، والمبلغ الشهري 100،
/// ويُحسب الشهر الحالي مقدمًا من يوم 1.
class MemberSelfStatusScreen extends StatefulWidget {
  const MemberSelfStatusScreen({super.key});

  @override
  State<MemberSelfStatusScreen> createState() => _MemberSelfStatusScreenState();
}

class _MemberSelfStatusScreenState extends State<MemberSelfStatusScreen> {
  final _memberRepo = MemberRepository();
  final _institutionRepo = InstitutionRepository();
  final _subRepo = SubscriptionRepository();
  static const _calculator = SubscriptionCalculator();

  static const double _monthlyAmount = 100.0;
  static final DateTime _subscriptionStart =
      DateTime(MemberPaymentHistory.firstAccountingYear, 1, 1);

  late Future<_SelfData?> _future;
  late Future<bool> _canViewScope;

  Future<bool> _checkScope() async {
    try {
      return await RepresentativeOverviewService().load() != null;
    } catch (_) {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
    _canViewScope = _checkScope();
  }

  Future<_SelfData?> _load() async {
    final memberId = PermissionService.currentUser?.memberId;
    if (memberId == null) return null;
    final member = await _memberRepo.getById(memberId);
    if (member == null) return null;
    final institution = await _institutionRepo.getById(member.institutionId);
    final now = DateTime.now();
    final history = MemberPaymentHistory.classify(
      await _subRepo.paymentsForMember(memberId),
      throughYear: now.year,
    );
    final totalPaid = history.paidTowardSubscriptions;

    final months = _calculator.monthsElapsed(
      firstDueDate: _subscriptionStart,
      referenceDate: now,
      statusDate:
          member.statusDate != null ? DateTime.parse(member.statusDate!) : null,
      isActive: member.membershipStatus == 'active',
    );
    final totalDue = _calculator.totalDue(
        monthsElapsed: months, monthlyAmount: _monthlyAmount);
    final remaining =
        _calculator.remainingBalance(totalDue: totalDue, totalPaid: totalPaid);

    return _SelfData(
      member: member,
      institution: institution,
      history: history,
      totalPaid: totalPaid,
      totalDue: totalDue,
      remaining: remaining,
      monthsElapsed: months,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('وضعيتي المالية'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) async {
              final user = PermissionService.currentUser;
              if (value == 'password' && user != null) {
                await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) =>
                      ChangePasswordScreen(userId: user.id, isForced: false),
                ));
              } else if (value == 'logout') {
                await AuthService().logout();
                if (context.mounted) {
                  Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const AuthGate()),
                      (route) => false);
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'password', child: Text('تغيير كلمة المرور')),
              PopupMenuItem(value: 'logout', child: Text('تسجيل الخروج')),
            ],
          ),
        ],
      ),
      body: FutureBuilder<_SelfData?>(
        future: _future,
        builder: (context, snapshot) {
          if (!snapshot.hasData &&
              snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data;
          if (data == null) {
            return const Center(
                child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                  'تعذّر العثور على بيانات المنتسب المرتبطة بهذا الحساب.',
                  textAlign: TextAlign.center),
            ));
          }
          final m = data.member;
          return RefreshIndicator(
            onRefresh: () async {
              final f = _load();
              setState(() {
                _future = f;
                _canViewScope = _checkScope();
              });
              await f;
            },
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FutureBuilder<bool>(
                  future: _canViewScope,
                  builder: (context, scope) => scope.data == true
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: FilledButton.icon(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      const RepresentativeOverviewScreen()),
                            ),
                            icon: const Icon(Icons.groups_outlined),
                            label:
                                const Text('وضعية منتسبي المؤسسة أو المقاطعة'),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                Text(m.name, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(data.institution?.name ?? '—',
                    style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _row('الدليل المالي', m.guide ?? '—'),
                        _row('رقم البطاقة', m.cardNo ?? '—'),
                        _row('الهاتف', m.phone ?? '—'),
                        _row('الحالة', _statusLabel(m.membershipStatus)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('حالة الاشتراك منذ يناير 2026',
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        _row('الأشهر المستحقة', '${data.monthsElapsed}'),
                        _row('إجمالي المستحق',
                            '${data.totalDue.toStringAsFixed(0)} أوقية'),
                        _row('الدفعات المحتسبة',
                            '${data.totalPaid.toStringAsFixed(0)} أوقية'),
                        _row('المتبقي',
                            '${data.remaining.toStringAsFixed(0)} أوقية',
                            valueColor: data.remaining > 0
                                ? Colors.red.shade700
                                : Colors.green.shade700),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text('دفعات الاشتراك المحتسبة',
                    style: Theme.of(context).textTheme.titleMedium),
                if (data.history.accounted.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('لا توجد دفعات محتسبة في هذه الفترة.'),
                  )
                else
                  ...data.history.accounted.map(_paymentTile),
                if (data.history.upcoming.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('دفعات مخصصة لسنوات قادمة',
                      style: Theme.of(context).textTheme.titleMedium),
                  ...data.history.upcoming.map(_paymentTile),
                ],
                const SizedBox(height: 12),
                Text('أرشيف الدفعات قبل 2026',
                    style: Theme.of(context).textTheme.titleMedium),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                      'هذه الدفعات محفوظة في السجل ولا تُخصم من مستحقات 2026 وما بعدها.'),
                ),
                if (data.history.archive.isEmpty)
                  const Text('لا توجد دفعات قديمة مسجلة.')
                else
                  ...data.history.archive.map(_paymentTile),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _paymentTile(SubscriptionPayment p) => Card(
        child: ListTile(
          title: Text('${p.subscriptionAmount.toStringAsFixed(0)} أوقية'),
          subtitle: Text('سنة الاستحقاق: ${p.paymentYear}'
              '${p.paymentMonth != null ? '، شهر ${p.paymentMonth}' : ''}'
              '${p.paymentDate != null ? '\nتاريخ القبض: ${p.paymentDate}' : ''}'),
          trailing: p.directToExecutive
              ? const Chip(label: Text('مباشر للتنفيذي'))
              : null,
        ),
      );

  Widget _row(String label, String value, {Color? valueColor}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.grey)),
            Text(value,
                style:
                    TextStyle(fontWeight: FontWeight.w600, color: valueColor)),
          ],
        ),
      );

  String _statusLabel(String status) => switch (status) {
        'active' => 'نشط',
        'inactive' => 'غير نشط',
        'suspended' => 'موقوف',
        _ => status,
      };
}

class _SelfData {
  final Member member;
  final Institution? institution;
  final MemberPaymentHistory history;
  final double totalPaid;
  final double totalDue;
  final double remaining;
  final int monthsElapsed;

  _SelfData({
    required this.member,
    required this.institution,
    required this.history,
    required this.totalPaid,
    required this.totalDue,
    required this.remaining,
    required this.monthsElapsed,
  });
}
