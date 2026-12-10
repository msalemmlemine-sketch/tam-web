import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../models/member.dart';
import '../../models/payment_method.dart';
import '../../models/subscription_payment.dart';
import '../../repositories/member_repository.dart';
import '../../repositories/subscription_repository.dart';
import '../../services/payment_receipt_service.dart';
import '../../services/cloud_config.dart';
import '../../services/cloud_sync_engine.dart';
import '../../services/sync_outbox.dart';
import '../../services/permission_service.dart';
import '../../widgets/payment_receipt_button.dart';

class SavedPayment {
  const SavedPayment(this.id, this.year);
  final int id;
  final int year;
}

Future<SavedPayment?> openPaymentEntry(BuildContext context, {int? year}) {
  if (!PermissionService.can(Permission.addPayments)) {
    return Future<SavedPayment?>.value(null);
  }
  return Navigator.of(context).push<SavedPayment>(
    MaterialPageRoute(builder: (_) => PaymentEntryScreen(initialYear: year)),
  );
}

void showSavedPaymentReceipt(BuildContext context, SavedPayment saved) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: const Text('حُفظت الدفعة. يمكنك عرض وصلها الآن.'),
      action: SnackBarAction(
        label: 'عرض الوصل',
        onPressed: () {
          if (context.mounted) openPaymentReceipt(context, saved.id);
        },
      ),
    ),
  );
}

class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({
    super.key,
    this.receiptSearch = false,
    this.recent = false,
    this.refreshVersion = 0,
  });
  final bool receiptSearch;
  final bool recent;
  final int refreshVersion;

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  final _subRepo = SubscriptionRepository();
  final _query = TextEditingController();
  int _year = DateTime.now().year;
  bool _allYears = false;
  late Future<List<SubscriptionPayment>> _future;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _allYears = widget.receiptSearch ||
        widget.recent ||
        PermissionService.role == AppRole.financeSecretary;
    _reload();
  }

  @override
  void didUpdateWidget(covariant SubscriptionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshVersion != widget.refreshVersion) _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  bool get _canRead => PermissionService.can(Permission.viewReports);

  void _reload() {
    final query = _query.text.trim();
    _future = !_canRead
        ? Future<List<SubscriptionPayment>>.value(const [])
        : query.isNotEmpty
            ? _subRepo.searchPayments(
                query: query, year: _allYears ? null : _year)
            : _allYears
                ? _subRepo.recentPayments(limit: 100)
                : _subRepo.paymentsForYear(_year);
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 240), () {
      if (mounted) setState(_reload);
    });
  }

  Future<void> _refresh() async {
    setState(_reload);
    try {
      await _future;
    } catch (_) {
      // FutureBuilder owns the retry/error presentation.
    }
  }

  void _changeYear(int delta) => setState(() {
        _year += delta;
        _reload();
      });

  Future<void> _add() async {
    final saved = await openPaymentEntry(
      context,
      year: _allYears ? null : _year,
    );
    if (saved == null || !mounted) return;
    setState(() {
      _year = saved.year;
      _query.clear();
      _debounce?.cancel();
      _reload();
    });
    showSavedPaymentReceipt(context, saved);
  }

  Future<void> _edit(SubscriptionPayment payment) async {
    if (!PermissionService.can(Permission.editPayments)) return;
    final saved = await Navigator.of(context).push<SavedPayment>(
      MaterialPageRoute(builder: (_) => PaymentEntryScreen(payment: payment)),
    );
    if (saved != null && mounted) await _refresh();
  }

  Future<void> _void(SubscriptionPayment payment) async {
    final id = payment.id;
    if (id == null || !PermissionService.can(Permission.deletePayments)) return;
    var note = '';
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: const Text('إلغاء الدفعة من الحسابات؟'),
          content: TextField(
            maxLength: 250,
            onChanged: (value) => refresh(() => note = value),
            decoration: const InputDecoration(
              labelText: 'سبب الإلغاء (إلزامي)',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('رجوع'),
            ),
            FilledButton(
              onPressed: note.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, note.trim()),
              child: const Text('تأكيد الإلغاء'),
            ),
          ],
        ),
      ),
    );
    if (reason == null || !mounted) return;
    try {
      final count = await _subRepo.voidPayment(id, reason: reason);
      if (!mounted) return;
      await _refresh();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            count == 0
                ? 'الدفعة ملغاة بالفعل.'
                : CloudConfig.enabled
                    ? 'أُزيلت الدفعة من الحسابات المحلية؛ جارٍ المزامنة.'
                    : 'أُزيلت الدفعة من الحسابات مع حفظ سجل التدقيق.',
          ),
        ),
      );
      if (CloudConfig.enabled) {
        try {
          await CloudSyncEngine().pushPending();
          final pending = await const SyncOutbox().hasPendingPayment(id);
          if (mounted) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  pending
                      ? 'الإلغاء محفوظ محليًا. لم يتأكد من السحابة بعد؛ راجع حالة المزامنة.'
                      : 'تمت مزامنة إلغاء الدفعة.',
                ),
              ),
            );
            await _refresh();
          }
        } catch (_) {
          if (mounted)
            messenger.showSnackBar(
              const SnackBar(
                content: Text('الإلغاء محفوظ محليًا، والمزامنة معلقة.'),
              ),
            );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لم تُلغَ الدفعة. تحقق من الصلاحية وأعد المحاولة.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canAdd = PermissionService.can(Permission.addPayments);
    final canEdit =
        !widget.receiptSearch && PermissionService.can(Permission.editPayments);
    final canDelete = PermissionService.can(Permission.deletePayments);
    if (!_canRead) {
      return Scaffold(
        appBar: AppBar(title: const Text('الدفعات')),
        body: const Center(child: Text('لا تملك صلاحية عرض الدفعات.')),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.receiptSearch ? 'البحث عن وصل دفع' : 'الدفعات والاشتراكات',
        ),
        actions: [
          IconButton(
            onPressed: _refresh,
            tooltip: 'تحديث الدفعات',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('تسجيل دفعة'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              key: const ValueKey('payment-search'),
              controller: _query,
              autofocus: widget.receiptSearch,
              textInputAction: TextInputAction.search,
              onChanged: _searchChanged,
              onSubmitted: (_) {
                _debounce?.cancel();
                setState(_reload);
              },
              decoration: InputDecoration(
                labelText: 'ابحث بالاسم أو الدليل أو البطاقة أو المرجع',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _query,
                  builder: (_, value, child) => value.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          onPressed: () {
                            _query.clear();
                            _debounce?.cancel();
                            setState(_reload);
                          },
                          tooltip: 'مسح البحث',
                          icon: const Icon(Icons.clear),
                        ),
                ),
              ),
            ),
          ),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                label: const Text('كل السنوات'),
                selected: _allYears,
                onSelected: (value) => setState(() {
                  _allYears = value;
                  _reload();
                }),
              ),
              if (!_allYears) ...[
                IconButton(
                  onPressed: () => _changeYear(-1),
                  tooltip: 'سنة الاستحقاق السابقة',
                  icon: const Icon(Icons.chevron_right),
                ),
                Text('استحقاق $_year'),
                IconButton(
                  onPressed: () => _changeYear(1),
                  tooltip: 'سنة الاستحقاق التالية',
                  icon: const Icon(Icons.chevron_left),
                ),
              ],
            ],
          ),
          Expanded(
            child: FutureBuilder<List<SubscriptionPayment>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: _refresh,
                      child: const Text('تعذّر جلب الدفعات. أعد المحاولة'),
                    ),
                  );
                }
                final payments = snapshot.data ?? const <SubscriptionPayment>[];
                if (payments.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(
                            child: Text(
                              _query.text.trim().isNotEmpty
                                  ? 'لا توجد دفعات تطابق البحث. جرّب اسمًا آخر أو اختر كل السنوات.'
                                  : 'لا توجد دفعات مسجّلة في هذا النطاق.',
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }
                final total = payments.fold<double>(
                  0,
                  (sum, p) => sum + p.totalAmount,
                );
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              _allYears && _query.text.trim().isEmpty
                                  ? 'أحدث ${payments.length} دفعة'
                                  : '${payments.length} دفعة معروضة',
                            ),
                          ),
                          Text(
                            'مجموع المعروض: ${PaymentReceipt.amount(total)}',
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _refresh,
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 88),
                          itemCount: payments.length,
                          itemBuilder: (context, index) {
                            final p = payments[index];
                            return PaymentOperationTile(
                              payment: p,
                              menu: p.id == null || !canEdit && !canDelete
                                  ? null
                                  : PopupMenuButton<String>(
                                      tooltip: 'خيارات الدفعة',
                                      onSelected: (value) =>
                                          value == 'edit' ? _edit(p) : _void(p),
                                      itemBuilder: (_) => [
                                        if (canEdit)
                                          const PopupMenuItem(
                                            value: 'edit',
                                            child: Text('تعديل/تصحيح'),
                                          ),
                                        if (canDelete)
                                          const PopupMenuItem(
                                            value: 'void',
                                            child: Text('إلغاء الدفعة (موثّق)'),
                                          ),
                                      ],
                                    ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class PaymentOperationTile extends StatelessWidget {
  const PaymentOperationTile({super.key, required this.payment, this.menu});
  final SubscriptionPayment payment;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final p = payment;
    final id = p.id;
    final payer = p.memberName?.trim();
    final name = payer != null && payer.isNotEmpty
        ? payer
        : p.memberId != null
            ? 'منتسب #${p.memberId}'
            : 'غير محدد الاسم';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final amount = PaymentReceipt.amount(p.totalAmount);
    final date = p.paymentDate;
    final guide = p.financialGuide?.trim();
    final reference = p.paymentReference?.trim();
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: id == null ? null : () => openPaymentReceipt(context, id),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        name,
                        textAlign: TextAlign.right,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        amount,
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        children: [
                          Text(
                            PaymentMethod.labelOf(p.paymentMethod),
                            style: labelStyle,
                          ),
                          if (date != null)
                            Text(
                              date,
                              textDirection: TextDirection.ltr,
                              style: labelStyle,
                            )
                          else
                            Text('تاريخ غير مسجل', style: labelStyle),
                        ],
                      ),
                      if (guide != null && guide.isNotEmpty)
                        Text('الدليل: \u2066$guide\u2069', style: labelStyle),
                      if (reference != null && reference.isNotEmpty)
                        Text(
                          'المرجع: $reference',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: labelStyle,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                PaymentReceiptButton(paymentId: id),
                if (menu != null) menu!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PaymentEntryScreen extends StatefulWidget {
  const PaymentEntryScreen({
    super.key,
    this.payment,
    this.initialYear,
    this.memberLookup,
    this.paymentRepository,
  });
  final SubscriptionPayment? payment;
  final int? initialYear;
  final Future<List<Member>> Function(String query)? memberLookup;
  final SubscriptionRepository? paymentRepository;

  @override
  State<PaymentEntryScreen> createState() => _PaymentEntryScreenState();
}

class _PaymentEntryScreenState extends State<PaymentEntryScreen> {
  final _memberRepo = MemberRepository();
  late final _subRepo = widget.paymentRepository ?? SubscriptionRepository();
  final _formKey = GlobalKey<FormState>();
  final _searchCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _cardFeeCtrl = TextEditingController();
  final _referenceCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  Member? _selectedMember;
  List<Member> _suggestions = [];
  late int _year;
  late DateTime _date;
  late bool _dateKnown;
  String _method = PaymentMethod.cash.key;
  bool _directToExecutive = false;
  bool _saving = false;
  bool _searching = false;
  String? _lookupMessage;
  Timer? _debounce;
  int _request = 0;

  bool get _editing => widget.payment != null;
  bool get _canSave => PermissionService.can(
        _editing ? Permission.editPayments : Permission.addPayments,
      );

  String _digits(String value) =>
      value.replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (match) {
        final code = match[0]!.codeUnitAt(0);
        return (code >= 0x06f0 ? code - 0x06f0 : code - 0x0660).toString();
      }).replaceAll('٫', '.');

  double? _parseAmount(String value) {
    final raw = _digits(value.trim());
    if (!RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(raw)) return null;
    final amount = double.tryParse(raw);
    return amount?.isFinite == true ? amount : null;
  }

  @override
  void initState() {
    super.initState();
    final p = widget.payment;
    _amountCtrl.text = p?.subscriptionAmount.toString() ?? '';
    _cardFeeCtrl.text = p?.cardFee.toString() ?? '0';
    _referenceCtrl.text = p?.paymentReference ?? '';
    _notesCtrl.text = p?.notes ?? '';
    _year = p?.paymentYear ?? widget.initialYear ?? DateTime.now().year;
    final recordedDate = DateTime.tryParse(p?.paymentDate ?? '');
    _date = recordedDate ?? DateTime.now();
    _dateKnown = p == null || recordedDate != null;
    _method = p?.paymentMethod ?? PaymentMethod.cash.key;
    if (!PaymentMethod.all.any((method) => method.key == _method)) {
      _method = PaymentMethod.cash.key;
    }
    _directToExecutive = p?.directToExecutive ?? false;
    if (p != null) {
      _searchCtrl.text = p.memberName ?? '';
      _selectedMember = Member(
        id: p.memberId,
        districtId: 0,
        institutionId: 0,
        name: p.memberName ?? '',
        guide: p.financialGuide,
        cardNo: p.cardNo,
        createdAt: p.createdAt,
        updatedAt: p.createdAt,
      );
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final controller in [
      _searchCtrl,
      _amountCtrl,
      _cardFeeCtrl,
      _referenceCtrl,
      _notesCtrl,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _searchChanged(String value) {
    _debounce?.cancel();
    final request = ++_request;
    final query = value.trim();
    setState(() {
      _selectedMember = null;
      _suggestions = [];
      _lookupMessage = null;
      _searching = query.length >= 2;
    });
    if (query.length < 2) return;
    _debounce = Timer(
      const Duration(milliseconds: 200),
      () => _search(query, request),
    );
  }

  Future<void> _search(String query, int request) async {
    try {
      final lookup = widget.memberLookup;
      final results = await (lookup?.call(query) ??
          _memberRepo.search(query: query, limit: 12));
      if (!mounted || request != _request) return;
      setState(() {
        _suggestions = results.where((member) => member.id != null).toList();
        _searching = false;
        _lookupMessage =
            _suggestions.isEmpty ? 'لم يُعثر على منتسب يطابق البحث.' : null;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _searching = false;
        _lookupMessage = 'تعذّر البحث. أعد المحاولة.';
      });
    }
  }

  Future<void> _changeDate() async {
    final now = DateTime.now();
    final initial = DateUtils.dateOnly(_date);
    final selected = await showDatePicker(
      context: context,
      firstDate: initial.year < 2000 ? initial : DateTime(2000),
      lastDate: initial.isAfter(now) ? initial : DateUtils.dateOnly(now),
      initialDate: initial,
    );
    if (selected != null && mounted) {
      setState(() {
        _date = selected;
        _dateKnown = true;
      });
    }
  }

  Future<void> _save() async {
    if (_saving || !_canSave) return;
    final member = _selectedMember;
    if (member == null || !_editing && member.id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر المنتسب من نتائج البحث أولًا.')),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    final subAmount = _parseAmount(_amountCtrl.text);
    final cardFee = _cardFeeCtrl.text.trim().isEmpty
        ? 0.0
        : _parseAmount(_cardFeeCtrl.text);
    if (subAmount == null ||
        subAmount <= 0 ||
        cardFee == null ||
        !(subAmount + cardFee).isFinite) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('راجع مبلغ الاشتراك ورسم البطاقة في التفاصيل.'),
        ),
      );
      return;
    }
    final now = DateTime.now().toIso8601String();
    final p = SubscriptionPayment(
      id: widget.payment?.id,
      memberId: member.id,
      memberName: member.name,
      financialGuide: member.guide,
      cardNo: member.cardNo,
      paymentYear: _year,
      paymentMonth: _dateKnown ? _date.month : widget.payment?.paymentMonth,
      paymentDate: _dateKnown
          ? PaymentReceipt.displayDate(_date)
          : widget.payment?.paymentDate,
      subscriptionAmount: subAmount,
      cardFee: cardFee,
      totalAmount: subAmount + cardFee,
      source: widget.payment?.source ?? 'manual',
      sourceName: widget.payment?.sourceName,
      paymentMethod: _method,
      paymentReference: _referenceCtrl.text.trim().isEmpty
          ? null
          : _referenceCtrl.text.trim(),
      matchedBy: widget.payment?.matchedBy,
      directToExecutive: _directToExecutive,
      importBatchId: widget.payment?.importBatchId,
      rowHash: widget.payment?.rowHash,
      notes: _notesCtrl.text.trim(),
      createdAt: widget.payment?.createdAt ?? now,
    );
    setState(() => _saving = true);
    try {
      final int savedId;
      if (_editing) {
        await _subRepo.updatePayment(p);
        savedId = p.id!;
      } else {
        savedId = await _subRepo.recordPayment(p);
      }
      if (mounted) Navigator.pop(context, SavedPayment(savedId, p.paymentYear));
    } catch (error) {
      if (mounted) {
        final message = error is StateError &&
                error.message == 'ألغِ الدفعة الصادر وصلها ثم سجّل التصحيح.'
            ? error.message
            : 'تعذّر حفظ الدفعة. تحقق من البيانات والصلاحية.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String get _displayDate =>
      _dateKnown ? PaymentReceipt.displayDate(_date) : 'تاريخ غير مسجّل';

  @override
  Widget build(BuildContext context) {
    final nowYear = DateTime.now().year;
    final years = <int>{
      _year,
      for (var year = nowYear - 5; year <= nowYear + 1; year++) year,
    }.toList()
      ..sort();
    return Scaffold(
      appBar: AppBar(title: Text(_editing ? 'تصحيح الدفعة' : 'تسجيل دفعة')),
      body: !_canSave
          ? const Center(child: Text('لا تملك صلاحية حفظ الدفعات.'))
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    key: const ValueKey('payer-search'),
                    controller: _searchCtrl,
                    onChanged: _searchChanged,
                    autofocus: !_editing,
                    readOnly: _editing || _saving,
                    decoration: InputDecoration(
                      labelText: 'المنتسب: الاسم أو الدليل أو البطاقة',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _selectedMember == null
                          ? null
                          : const Icon(Icons.check),
                    ),
                  ),
                  if (_searching) const LinearProgressIndicator(),
                  if (_lookupMessage != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(_lookupMessage!),
                    ),
                  for (final member in _suggestions)
                    ListTile(
                      title: Text(
                        member.name,
                        textDirection: TextDirection.rtl,
                        textAlign: TextAlign.right,
                      ),
                      subtitle: Text(
                        [
                          if (member.guide?.isNotEmpty == true)
                            'الدليل: ${member.guide}',
                          if (member.cardNo?.isNotEmpty == true)
                            'البطاقة: ${member.cardNo}',
                        ].join(' • '),
                      ),
                      onTap: () {
                        _debounce?.cancel();
                        _request++;
                        setState(() {
                          _selectedMember = member;
                          _searchCtrl.text = member.name;
                          _suggestions = [];
                          _searching = false;
                        });
                        FocusScope.of(context).nextFocus();
                      },
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _amountCtrl,
                    enabled: !_saving,
                    decoration: const InputDecoration(
                      labelText: 'قيمة الاشتراك المدفوعة (أوقية) *',
                    ),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: (value) => (_parseAmount(value ?? '') ?? 0) <= 0
                        ? 'أدخل مبلغًا صحيحًا أكبر من صفر.'
                        : null,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'يوزّع الاشتراك حسب أقدم الاستحقاقات في السنة المختارة. '
                    'إذا أتاحت لوحة المفاتيح الإملاء، راجع المبلغ والمنتسب قبل الحفظ.',
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _method,
                    decoration: const InputDecoration(
                      labelText: 'طريقة السداد *',
                    ),
                    items: [
                      for (final m in PaymentMethod.all)
                        DropdownMenuItem(value: m.key, child: Text(m.label)),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() {
                              _method = value ?? _method;
                              if (PaymentMethod.isCash(_method))
                                _referenceCtrl.clear();
                            }),
                  ),
                  const SizedBox(height: 12),
                  if (PaymentMethod.isElectronic(_method))
                    TextFormField(
                      controller: _referenceCtrl,
                      enabled: !_saving,
                      decoration: const InputDecoration(
                        labelText: 'رقم العملية أو المرجع *',
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                              ? 'أدخل رقم العملية أو المرجع.'
                              : null,
                    ),
                  ExpansionTile(
                    title: const Text('تاريخ الدفعة والتفاصيل الإضافية'),
                    subtitle: Text('$_displayDate • استحقاق $_year'),
                    children: [
                      ListTile(
                        title: const Text('تاريخ استلام الدفعة'),
                        subtitle: Text(_displayDate),
                        trailing: const Icon(Icons.calendar_month),
                        onTap: _saving ? null : _changeDate,
                      ),
                      DropdownButtonFormField<int>(
                        initialValue: _year,
                        decoration: const InputDecoration(
                          labelText: 'سنة الاستحقاق',
                        ),
                        items: [
                          for (final year in years)
                            DropdownMenuItem(value: year, child: Text('$year')),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _year = value ?? _year),
                      ),
                      TextFormField(
                        controller: _cardFeeCtrl,
                        enabled: !_saving,
                        decoration: const InputDecoration(
                          labelText: 'رسم البطاقة (أوقية)',
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        validator: (value) =>
                            (value?.trim().isNotEmpty ?? false) &&
                                    _parseAmount(value!) == null
                                ? 'رسم البطاقة غير صحيح.'
                                : null,
                      ),
                      SwitchListTile(
                        value: _directToExecutive,
                        onChanged: _saving
                            ? null
                            : (value) =>
                                setState(() => _directToExecutive = value),
                        title: const Text('دفعة مباشرة للتنفيذي (بلا توزيع)'),
                      ),
                      TextFormField(
                        controller: _notesCtrl,
                        enabled: !_saving,
                        decoration: const InputDecoration(labelText: 'ملاحظات'),
                        maxLines: 2,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(_editing ? 'حفظ التصحيح' : 'حفظ الدفعة'),
                  ),
                ],
              ),
            ),
    );
  }
}
