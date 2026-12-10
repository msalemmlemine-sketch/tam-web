import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../models/subscription_payment.dart';
import '../../repositories/district_repository.dart';
import '../../repositories/member_repository.dart';
import '../../repositories/subscription_repository.dart';
import '../../services/fund_service.dart';
import '../../services/payment_receipt_service.dart';
import '../../services/permission_service.dart';
import '../../widgets/app_widgets.dart';
import '../fund/fund_screen.dart';
import '../members/member_form_screen.dart';
import '../settings/member_import_screen.dart';
import '../subscriptions/subscriptions_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.refreshVersion = 0});
  final int refreshVersion;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _memberRepo = MemberRepository();
  final _districtRepo = DistrictRepository();
  final _subscriptions = SubscriptionRepository();
  final _fund = FundService();
  late Future<({int members, int districts})> _metrics;
  late Future<List<SubscriptionPayment>> _recent;
  Future<OfficeFinancesSummary>? _offices;

  bool get _canReadPayments => PermissionService.can(Permission.viewReports);

  @override
  void initState() {
    super.initState();
    _startLoad();
  }

  @override
  void didUpdateWidget(covariant DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshVersion != widget.refreshVersion) _startLoad();
  }

  void _startLoad() {
    _metrics =
        _canReadPayments || PermissionService.can(Permission.manageMembers)
            ? _loadMetrics()
            : Future.value((members: 0, districts: 0));
    _recent = _canReadPayments
        ? _subscriptions.recentPayments()
        : Future<List<SubscriptionPayment>>.value(const []);
    _offices = _canReadPayments
        ? _fund.officeFinancesForYear(DateTime.now().year)
        : null;
  }

  Future<({int members, int districts})> _loadMetrics() async {
    final members = await _memberRepo.countAll();
    final districts = await _districtRepo.getAll();
    return (members: members, districts: districts.length);
  }

  Future<void> _refresh() async {
    setState(_startLoad);
    try {
      await Future.wait<Object?>([
        _metrics,
        _recent,
        if (_offices != null) _offices!,
      ]);
    } catch (_) {
      // Each section exposes its own retry and does not hide the quick actions.
    }
  }

  Future<void> _openPayments({bool findReceipt = false}) async {
    if (!_canReadPayments) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) =>
          SubscriptionsScreen(receiptSearch: findReceipt, recent: true),
    ));
    if (mounted) await _refresh();
  }

  Future<void> _register() async {
    final saved = await openPaymentEntry(context);
    if (saved == null || !mounted) return;
    showSavedPaymentReceipt(context, saved);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final canAdd = PermissionService.can(Permission.addPayments);
    final canManage = PermissionService.can(Permission.manageMembers);
    final canImport = PermissionService.can(Permission.importData);
    if (!canManage && !_canReadPayments && !canAdd) {
      return const Scaffold(
          body: Center(child: Text('لا تملك صلاحية عرض لوحة التحكم.')));
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة التحكم'),
        actions: [
          IconButton(
            onPressed: _refresh,
            tooltip: 'تحديث',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Card(
              color: scheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Image.asset('assets/icon.png',
                            width: 64, height: 64, fit: BoxFit.contain,
                            semanticLabel: 'شعار تحالف أساتذة موريتانيا'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('تحالف أساتذة موريتانيا',
                          style: theme.textTheme.titleMedium),
                    ),
                  ],
                ),
              ),
            ),
            if (canAdd || _canReadPayments)
              AppSection(
                title: 'إجراءات سريعة',
                child: LayoutBuilder(
                  builder: (context, limits) {
                    final wide = limits.maxWidth >= 390 &&
                        MediaQuery.textScalerOf(context).scale(12) <= 15;
                    final width =
                        wide ? (limits.maxWidth - 8) / 2 : limits.maxWidth;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (canAdd)
                          SizedBox(
                            width: width,
                            child: FilledButton.icon(
                              onPressed: _register,
                              icon: const Icon(Icons.add),
                              label: const Text('تسجيل دفعة'),
                            ),
                          ),
                        if (_canReadPayments)
                          SizedBox(
                            width: width,
                            child: OutlinedButton.icon(
                              onPressed: () => _openPayments(findReceipt: true),
                              icon: const Icon(Icons.search),
                              label: const Text('البحث عن وصل'),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            if (_canReadPayments)
              AppSection(
                title: 'أحدث الدفعات',
                subtitle: 'من السجل المتاح على هذا الجهاز',
                trailing: TextButton(
                  onPressed: _openPayments,
                  child: const Text('عرض الكل'),
                ),
                child: FutureBuilder<List<SubscriptionPayment>>(
                  future: _recent,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    if (snapshot.hasError) {
                      return TextButton(
                        onPressed: _refresh,
                        child: const Text('تعذّر جلب الدفعات. أعد المحاولة'),
                      );
                    }
                    final items =
                        snapshot.data ?? const <SubscriptionPayment>[];
                    if (items.isEmpty)
                      return const Text('لا توجد دفعات مسجّلة.');
                    return Column(
                      children: [
                        for (final payment in items)
                          PaymentOperationTile(payment: payment),
                      ],
                    );
                  },
                ),
              ),
            if (_canReadPayments)
              AppSection(
                title: 'المكتب التنفيذي والمكتب الجهوي',
                subtitle: 'السنة المالية ${DateTime.now().year}',
                trailing: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const FundScreen()),
                  ),
                  child: const Text('التفاصيل'),
                ),
                child: FutureBuilder<OfficeFinancesSummary>(
                  future: _offices,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    final finances = snapshot.data;
                    if (snapshot.hasError || finances == null) {
                      return TextButton(
                        onPressed: _refresh,
                        child: const Text('تعذّر تحميل الملخص. أعد المحاولة'),
                      );
                    }
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _OfficeLine('حصة التنفيذي من التوزيع',
                                finances.executiveCalculatedShare),
                            _OfficeLine('دفعات مباشرة إلى التنفيذي',
                                finances.directToExecutive),
                            _OfficeLine('إجمالي التنفيذي (محسوب)',
                                finances.executiveTotalShare),
                            const Divider(),
                            _OfficeLine('حصة الجهوي من التوزيع',
                                finances.regionalCalculatedShare),
                            _OfficeLine('المصروفات الجهوية المسجّلة',
                                finances.regionalRecordedExpenses),
                            _OfficeLine('الرصيد الدفتري الجهوي (محسوب)',
                                finances.regionalBookBalance),
                            const SizedBox(height: 8),
                            const Text(
                                'الحصص محسوبة من السجل، وليست تحويلات بين المكتبين.'),
                            if (!finances.hasReconciledSplit)
                              const Text(
                                  'نسب التوزيع لا تجمع 100٪؛ راجع الإعدادات.'),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            AppSection(
              title: 'ملخص المؤسسة',
              child: FutureBuilder<({int members, int districts})>(
                future: _metrics,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const LinearProgressIndicator();
                  }
                  final counts = snapshot.data;
                  if (snapshot.hasError || counts == null) {
                    return TextButton(
                      onPressed: _refresh,
                      child: const Text('تعذّر تحميل الإحصاءات. أعد المحاولة'),
                    );
                  }
                  return Row(
                    children: [
                      Expanded(
                        child: MetricCard(
                          icon: Icons.people_alt_rounded,
                          label: 'المنتسبون',
                          value: '${counts.members}',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: MetricCard(
                          icon: Icons.location_city_rounded,
                          label: 'المقاطعات',
                          value: '${counts.districts}',
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            if (canManage || canImport)
              AppSection(
                title: 'شؤون المنتسبين',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (canManage)
                      OutlinedButton.icon(
                        onPressed: () async {
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute(
                                builder: (_) => const MemberFormScreen()),
                          );
                          if (mounted) await _refresh();
                        },
                        icon: const Icon(Icons.person_add_alt_1),
                        label: const Text('إضافة منتسب'),
                      ),
                    if (canImport)
                      OutlinedButton.icon(
                        onPressed: () async {
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute(
                                builder: (_) => const MemberImportScreen()),
                          );
                          if (mounted) await _refresh();
                        },
                        icon: const Icon(Icons.upload_file_rounded),
                        label: const Text('استيراد CSV'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _OfficeLine extends StatelessWidget {
  const _OfficeLine(this.label, this.amount);

  final String label;
  final num amount;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            const SizedBox(width: 8),
            Text(PaymentReceipt.amount(amount),
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );
}
