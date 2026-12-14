import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import '../../models/app_role.dart';
import '../../models/payment_method.dart';
import '../../services/auth_service.dart';
import '../../services/permission_service.dart';
import '../../services/subscription_ledger.dart';
import '../../services/union_audit_pdf.dart';
import '../../services/union_audit_service.dart';
import '../auth_gate.dart';

enum _Report {
  debts('المتأخرات', Icons.warning_amber_rounded),
  payments('الدفعات', Icons.receipt_long_outlined),
  members('المنتسبون', Icons.people_outline),
  institutions('المؤسسات', Icons.school_outlined),
  districts('المقاطعات', Icons.location_city_outlined),
  expenses('المصروفات', Icons.account_balance_wallet_outlined),
  openings('الأرصدة الافتتاحية', Icons.account_balance_outlined);

  const _Report(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _ReceiptFilter {
  live('المعتمدة'),
  archive('أرشيف قبل 2026'),
  voided('الملغاة'),
  review('تحتاج مراجعة');

  const _ReceiptFilter(this.label);
  final String label;
}

typedef _Item = ({String label, String detail, AuditRow row});

class UnionAuditScreen extends StatefulWidget {
  const UnionAuditScreen({super.key, this.service});
  final UnionAuditReader? service;

  @override
  State<UnionAuditScreen> createState() => _UnionAuditScreenState();
}

class _UnionAuditScreenState extends State<UnionAuditScreen>
    with WidgetsBindingObserver {
  late final UnionAuditReader _service = widget.service ?? UnionAuditService();
  late final String? _user = PermissionService.currentUser?.cloudUserId;
  final _search = TextEditingController();
  UnionAuditSnapshot? _data;
  bool _loading = true, _foreground = true, _exporting = false;
  int _generation = 0, _limit = 40, _tab = 0;
  bool _verifying = false;
  Timer? _timer;
  int? _year;
  Object? _district, _institution;
  AuditRow? _selected;
  DateTimeRange? _cashDates;
  String? _method;
  _Report _report = _Report.debts;
  _ReceiptFilter _receiptFilter = _ReceiptFilter.live;
  final _number = NumberFormat.decimalPattern('en');
  String _isoDay(DateTime day) => day.toIso8601String().split('T').first;

  bool get _eligible =>
      _foreground &&
      _user != null &&
      PermissionService.role == AppRole.auditor &&
      PermissionService.currentUser?.cloudUserId == _user &&
      PermissionService.currentUser?.isActive == true &&
      PermissionService.currentUser?.mustChangePassword == false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _revalidate());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _refresh();
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _clear();
    }
  }

  void _clear() {
    if (!mounted) return;
    setState(() {
      _generation++;
      _data = null;
      _selected = null;
      _loading = false;
    });
  }

  Future<void> _revalidate() async {
    if (_data == null || _verifying) return;
    if (!_eligible) {
      _clear();
      return;
    }
    final generation = _generation;
    _verifying = true;
    try {
      await _service.checkAccess(_user!).timeout(auditRequestTimeout);
    } catch (_) {
      if (generation == _generation) _clear();
    } finally {
      _verifying = false;
    }
  }

  Future<void> _refresh() async {
    if (!_foreground || !mounted) return;
    final generation = ++_generation;
    setState(() {
      _data = null;
      _selected = null;
      _loading = true;
    });
    UnionAuditSnapshot? next;
    if (_eligible) {
      try {
        next = await _service.load(_user!).timeout(auditRequestTimeout);
      } catch (_) {
        // No local snapshot is displayed when verification fails.
      }
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _data = _eligible ? next : null;
      _loading = false;
    });
  }

  String _n(num value) => _number.format(value);
  String _label(Object? value) =>
      value == null || '$value'.trim().isEmpty ? '—' : '$value';
  String _shortDay(Object? value) {
    final day = DateTime.tryParse(_label(value));
    return day == null ? 'غير مسجّل' : _isoDay(day);
  }

  String _ratio(UnionAuditTotals t) =>
      t.due == 0 ? '—' : '${(100 * t.settled / t.due).toStringAsFixed(1)}%';
  String _balance(UnionAuditTotals t) =>
      'المستحق: ${_n(t.due)}   •   المسدّد: ${_n(t.settled)}\nالمتبقي: ${_n(t.remaining)} أوقية   •   نسبة السداد: ${_ratio(t)}';

  bool _inScope(AuditRow row) =>
      (_district == null || row['district_id'] == _district) &&
      (_institution == null || row['institution_id'] == _institution);

  Map<Object?, AuditRow> _byId(List<AuditRow> rows) =>
      {for (final row in rows) row['id']: row};

  bool _receiptMatches(
      UnionAuditSnapshot data, AuditRow row, Map<Object?, AuditRow> members) {
    if (_receiptFilter != _ReceiptFilter.archive &&
        _year != null &&
        row['payment_year'] != _year) return false;
    if (_method != null && (row['payment_method'] ?? 'cash') != _method)
      return false;
    final dates = _cashDates;
    if (dates != null) {
      final raw = DateTime.tryParse(_label(row['payment_date']));
      if (raw == null) return false;
      final day = calendarDay(raw);
      if (day.isBefore(dates.start) || day.isAfter(dates.end)) return false;
    }
    final member = members[row['member_id']];
    if (_district != null || _institution != null) {
      if (member == null || !_inScope(member)) return false;
    }
    final archived =
        ledgerUnits(row['payment_year']) < subscriptionBaselineYear;
    final voided = row['voided_at'] != null;
    return switch (_receiptFilter) {
      _ReceiptFilter.live => data.isLiveReceipt(row),
      _ReceiptFilter.archive => archived && !voided,
      _ReceiptFilter.voided => voided,
      _ReceiptFilter.review => !archived &&
          !voided &&
          (member == null ||
              !data.memberLedgers.containsKey(row['member_id']) ||
              !data.isLiveReceipt(row) ||
              (data.paymentMatches[row]?.unallocated ?? 0) > 0 ||
              (ledgerUnits(row['subscription_amount']) != 0 &&
                  data.paymentMatches[row] == null)),
    };
  }

  String _paymentState(
      UnionAuditSnapshot data, AuditRow row, Map<Object?, AuditRow> members) {
    if (row['voided_at'] != null) return 'ملغاة، لا تُحتسب';
    if (ledgerUnits(row['payment_year']) < subscriptionBaselineYear) {
      return 'أرشيف، لا يُحتسب ضمن الديون الحالية';
    }
    if (!data.isLiveReceipt(row)) return 'خارج تاريخ التقرير';
    if (members[row['member_id']] == null) return 'دفعة غير مرتبطة بمنتسب';
    if (!data.memberLedgers.containsKey(row['member_id'])) {
      return 'المنتسب خارج حساب الاشتراكات الحالي';
    }
    final match = data.paymentMatches[row];
    if (match == null) {
      return ledgerUnits(row['subscription_amount']) == 0
          ? 'لا يوجد اشتراك قابل للتخصيص'
          : 'حركة تحتاج مراجعة؛ لا تخصيص فردي مؤكد';
    }
    return 'المطبّق على الدين: ${_n(match.applied)} • رصيد غير مخصّص: ${_n(match.unallocated)}';
  }

  List<_Item> _rows(UnionAuditSnapshot data) {
    final members = _byId(data.members);
    final schools = _byId(data.institutions);
    final districts = _byId(data.districts);
    final rows = <_Item>[];
    switch (_report) {
      case _Report.members:
      case _Report.debts:
        final scoped = data.members.where(_inScope).toList();
        if (_report == _Report.debts) {
          scoped.removeWhere(
              (r) => data.totalsFor(r['id'], _year).remaining <= 0);
          scoped.sort((a, b) => data
              .totalsFor(b['id'], _year)
              .remaining
              .compareTo(data.totalsFor(a['id'], _year).remaining));
        }
        for (final r in scoped) {
          final t = data.totalsFor(r['id'], _year);
          rows.add((
            label: _label(r['name']),
            row: r,
            detail: '${_label(schools[r['institution_id']]?['name'])} • ${_label(districts[r['district_id']]?['name'])}'
                '\nالدليل: ${_label(r['guide'])}\n${r['is_archived'] == true ? 'مؤرشف؛ خارج الحساب الحالي' : _balance(t)}'
          ));
        }
      case _Report.payments:
        final scoped = data.payments
            .where((r) => _receiptMatches(data, r, members))
            .toList()
          ..sort((a, b) {
            final ad = a['payment_date'];
            final bd = b['payment_date'];
            if (ad == null && bd != null) return 1;
            if (ad != null && bd == null) return -1;
            final date = '${ad ?? a['created_at']}'
                .compareTo('${bd ?? b['created_at']}');
            return date == 0 ? '${a['id']}'.compareTo('${b['id']}') : date;
          });
        for (final r in scoped) {
          rows.add((
            label: _label(members[r['member_id']]?['name'] ?? r['member_name']),
            row: r,
            detail: 'الدفع: ${_shortDay(r['payment_date'])} • الاستحقاق: ${_label(r['payment_year'])}'
                '\nاشتراك: ${_label(r['subscription_amount'])} • بطاقة: ${_label(r['card_fee'])} • الإجمالي: ${_label(r['total_amount'])} أوقية'
                '\n${_paymentState(data, r, members)}'
          ));
        }
      case _Report.institutions:
      case _Report.districts:
        final isSchool = _report == _Report.institutions;
        final totals = <Object?, UnionAuditTotals>{};
        final active = <Object?, int>{};
        for (final m in data.members.where(_inScope)) {
          final id = m[isSchool ? 'institution_id' : 'district_id'];
          totals.update(id, (a) => a + data.totalsFor(m['id'], _year),
              ifAbsent: () => data.totalsFor(m['id'], _year));
          if (m['is_archived'] != true && m['membership_status'] == 'active') {
            active.update(id, (a) => a + 1, ifAbsent: () => 1);
          }
        }
        final groups = (isSchool ? data.institutions : data.districts)
            .where((r) =>
                (_district == null ||
                    (isSchool ? r['district_id'] : r['id']) == _district) &&
                (!isSchool || _institution == null || r['id'] == _institution))
            .toList()
          ..sort((a, b) => (totals[b['id']]?.remaining ?? 0)
              .compareTo(totals[a['id']]?.remaining ?? 0));
        for (final r in groups) {
          final activeCount = active[r['id']] ?? 0;
          final staff = ledgerUnits(r['total_staff']);
          final density = staff > 0
              ? '${(100 * activeCount / staff).toStringAsFixed(1)}%'
              : '—';
          rows.add((
            label: _label(r['name']),
            row: r,
            detail: '${_balance(totals[r['id']] ?? UnionAuditTotals.zero)}\nمنتسبون نشطون: $activeCount'
                '${isSchool ? ' • إجمالي الطاقم: ${_label(r['total_staff'])} • الانتساب: $density\nSIPES: ${_label(r['sipes_members'])} • SNES: ${_label(r['snes_members'])} • نقابات أخرى: ${_label(r['other_union_members'])} • غير نقابيين: ${_label(r['non_union_staff'])}' : ''}'
          ));
        }
      case _Report.expenses:
      case _Report.openings:
        final isExpense = _report == _Report.expenses;
        for (final r in isExpense ? data.expenses : data.openings) {
          final year = isExpense
              ? DateTime.tryParse(_label(r['expense_date']))?.year
              : r['year'];
          if (_year != null && year != _year) continue;
          rows.add((
            label: _label(r[isExpense ? 'category' : 'year']),
            row: r,
            detail:
                '${_label(r['amount'])} أوقية • ${isExpense ? _shortDay(r['expense_date']) : ''}'
                    '\n${_label(r[isExpense ? 'description' : 'notes'])}'
          ));
        }
    }
    final q = _search.text.trim().toLowerCase();
    return q.isEmpty
        ? rows
        : rows
            .where((r) => '${r.label} ${r.detail}'.toLowerCase().contains(q))
            .toList();
  }

  Future<void> _logout() async {
    _foreground = false;
    _clear();
    try {
      await AuthService().logout();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthGate()), (_) => false);
    } catch (_) {
      _foreground = true;
      if (mounted) _message('تعذّر تسجيل الخروج. أعد المحاولة.');
    }
  }

  void _message(String value) {
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _export(UnionAuditSnapshot data, List<_Item> rows) async {
    final uid = _user;
    if (_exporting || !_eligible || rows.isEmpty || uid == null) return;
    final generation = _generation;
    final title = _report.label;
    final hasScope = _report != _Report.expenses && _report != _Report.openings;
    final filters = [
      if (_report == _Report.payments) _receiptFilter.label,
      if (_report == _Report.payments &&
          _receiptFilter == _ReceiptFilter.archive)
        'قبل 2026'
      else
        _year == null ? 'كل السنوات المحاسبية' : 'سنة الاستحقاق: $_year',
      if (_district != null) _label(_byId(data.districts)[_district]?['name']),
      if (hasScope && _institution != null)
        _label(_byId(data.institutions)[_institution]?['name']),
      if (_report == _Report.payments && _cashDates != null)
        'تاريخ الدفع: ${_isoDay(_cashDates!.start)} إلى ${_isoDay(_cashDates!.end)}',
      if (_report == _Report.payments && _method != null)
        PaymentMethod.labelOf(_method!),
      if (_search.text.trim().isNotEmpty) 'نتائج البحث',
    ].join(' • ');
    setState(() => _exporting = true);
    try {
      await _service.checkAccess(uid).timeout(auditRequestTimeout);
      if (!mounted || !_eligible || generation != _generation) return;
      final bytes = await buildUnionAuditPdf(
        title: title,
        filters: filters,
        asOf: _isoDay(data.asOf),
        rows: rows.map((r) => (r.label, r.detail)).toList(),
      );
      if (!mounted || !_eligible || generation != _generation) return;
      await _service.checkAccess(uid).timeout(auditRequestTimeout);
      if (!mounted || !_eligible || generation != _generation) return;
      await Printing.sharePdf(
          bytes: bytes, filename: 'TAM-audit-${_isoDay(data.asOf)}.pdf');
    } catch (_) {
      // An export must never leave a stale privileged view on access failure.
      if (generation == _generation) _clear();
      _message('تعذّر تصدير التقرير أو التحقّق من الصلاحية.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _resetRows() {
    _selected = null;
    _limit = 40;
  }

  void _open(_Report report, {AuditRow? selected}) => setState(() {
        _tab = 1;
        _report = report;
        _search.clear();
        _resetRows();
        _selected = selected;
      });

  Widget _reportHeader(UnionAuditSnapshot data, List<_Item> rows) {
    final scheme = Theme.of(context).colorScheme;
    final hideScope =
        _report == _Report.expenses || _report == _Report.openings;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<_Report>(
        initialValue: _report,
        key: ValueKey(_report),
        decoration: const InputDecoration(
            labelText: 'نوع التقرير', border: OutlineInputBorder()),
        items: [
          for (final r in _Report.values)
            DropdownMenuItem(value: r, child: Text(r.label))
        ],
        onChanged: (r) {
          if (r != null) _open(r);
        },
      ),
      const SizedBox(height: 12),
      TextField(
          controller: _search,
          decoration: const InputDecoration(
              labelText: 'بحث في التقرير',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder()),
          onChanged: (_) => setState(_resetRows)),
      const SizedBox(height: 8),
      ExpansionTile(
          title: const Text('السنة والنطاق'),
          leading: const Icon(Icons.filter_alt_outlined),
          subtitle: Text([
            if (_report == _Report.payments &&
                _receiptFilter == _ReceiptFilter.archive)
              'قبل 2026'
            else
              _year == null ? 'كل السنوات المحاسبية' : '$_year',
            if (!hideScope && _district != null)
              _label(_byId(data.districts)[_district]?['name']),
            if (!hideScope && _institution != null)
              _label(_byId(data.institutions)[_institution]?['name']),
          ].join(' • ')),
          childrenPadding: const EdgeInsets.all(12),
          children: [
            if (!(_report == _Report.payments &&
                _receiptFilter == _ReceiptFilter.archive))
              DropdownButtonFormField<int>(
                  initialValue: _year,
                  key: ValueKey(('year', _year)),
                  isExpanded: true,
                  decoration: InputDecoration(
                      labelText: hideScope ? 'السنة المالية' : 'سنة الاستحقاق'),
                  items: [
                    const DropdownMenuItem<int>(
                        value: null, child: Text('كل السنوات')),
                    for (var year = data.asOf.year;
                        year >= subscriptionBaselineYear;
                        year--)
                      DropdownMenuItem(value: year, child: Text('$year'))
                  ],
                  onChanged: (year) => setState(() {
                        _year = year;
                        _resetRows();
                      })),
            if (!hideScope) ...[
              _scopeField('المقاطعة', _district, data.districts, (value) {
                _district = value;
                _institution = null;
              }),
              _scopeField(
                  'المؤسسة',
                  _institution,
                  data.institutions.where((r) =>
                      _district == null || r['district_id'] == _district),
                  (value) {
                _institution = value;
              }),
            ],
            if (_report == _Report.payments) ...[
              DropdownButtonFormField<String>(
                key: ValueKey(('method', _method)),
                initialValue: _method,
                decoration: const InputDecoration(labelText: 'طريقة الدفع'),
                items: [
                  const DropdownMenuItem<String>(
                      value: null, child: Text('كل طرق الدفع')),
                  for (final method in PaymentMethod.all)
                    DropdownMenuItem(
                        value: method.key, child: Text(method.label)),
                ],
                onChanged: (v) => setState(() {
                  _method = v;
                  _resetRows();
                }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.date_range_outlined),
                title: Text(_cashDates == null
                    ? 'الفترة حسب تاريخ الدفع الفعلي'
                    : '${_isoDay(_cashDates!.start)} إلى ${_isoDay(_cashDates!.end)}'),
                onTap: () async {
                  final picked = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(1990),
                    lastDate: DateTime(data.asOf.year + 1, 12, 31),
                    initialDateRange: _cashDates,
                    helpText: 'الفترة حسب تاريخ الدفع الفعلي',
                  );
                  if (!mounted || !_eligible || _data != data || picked == null)
                    return;
                  setState(() {
                    _cashDates = picked;
                    _resetRows();
                  });
                },
                trailing: _cashDates == null
                    ? null
                    : IconButton(
                        tooltip: 'مسح الفترة',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          _cashDates = null;
                          _resetRows();
                        }),
                      ),
              ),
            ],
          ]),
      if (_report == _Report.payments)
        Wrap(spacing: 7, runSpacing: 4, children: [
          for (final f in _ReceiptFilter.values)
            ChoiceChip(
                label: Text(f.label),
                selected: f == _receiptFilter,
                onSelected: (_) => setState(() {
                      _receiptFilter = f;
                      _resetRows();
                    })),
        ]),
      if (_report == _Report.debts || _report == _Report.members)
        Card(
            child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(_balance(rows.fold(
                    UnionAuditTotals.zero,
                    (sum, row) =>
                        sum + data.totalsFor(row.row['id'], _year)))))),
      if (_report == _Report.payments)
        Card(
            child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                    'إجمالي السجلات المعروضة: ${_n(rows.fold<num>(0, (v, r) => v + ((r.row['total_amount'] as num?) ?? 0)))} أوقية\n'
                    'الاشتراكات والبطاقات مبالغ مختلفة. الملغى والأرشيف لا يسدّدان الدين الحالي.'))),
      Row(children: [
        Expanded(
            child: Text('${rows.length} سجل',
                style: TextStyle(color: scheme.onSurfaceVariant))),
        TextButton.icon(
            onPressed:
                rows.isEmpty || _exporting ? null : () => _export(data, rows),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: const Text('تصدير PDF')),
      ]),
    ]);
  }

  Widget _scopeField(String title, Object? selected, Iterable<AuditRow> options,
          void Function(Object?) select) =>
      DropdownButtonFormField<Object>(
        key: ValueKey((title, _district, selected)),
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(labelText: title),
        items: [
          const DropdownMenuItem<Object>(value: null, child: Text('الكل')),
          for (final r in options.where((r) => r['id'] != null))
            DropdownMenuItem(
                value: r['id'],
                child:
                    Text(_label(r['name']), overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => setState(() {
          select(v);
          _resetRows();
        }),
      );

  Widget _dashboard(UnionAuditSnapshot data) {
    final t = data.total;
    final affected = data.byMember.values.where((m) => m.remaining > 0).length;
    final scheme = Theme.of(context).colorScheme;
    return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(20)),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.admin_panel_settings_outlined, size: 34),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('تحالف أساتذة موريتانيا',
                          style: Theme.of(context).textTheme.titleLarge),
                      const Text('مراقب عام • قراءة فقط'),
                      Text('آخر تحديث: ${_isoDay(data.asOf)}'),
                    ])),
              ])),
          const SizedBox(height: 16),
          Text('وضعية الاشتراكات منذ 2026',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(_balance(t)),
                        if (t.due > 0) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                              value: (t.settled / t.due)
                                  .clamp(0.0, 1.0)
                                  .toDouble()),
                        ],
                        const SizedBox(height: 10),
                        Text(
                            'منتسبون عليهم متأخرات: $affected من ${data.byMember.length} في الحساب'),
                        Text(
                            'المؤسسات: ${data.institutions.length} • المقاطعات: ${data.districts.length}'),
                      ]))),
          const SizedBox(height: 14),
          Text('التقارير والتحليلات',
              style: Theme.of(context).textTheme.titleMedium),
          for (final r in _Report.values)
            Card(
                child: ListTile(
                    leading: Icon(r.icon),
                    title: Text(r.label),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(r))),
        ]);
  }

  Widget _rowDetails(UnionAuditSnapshot data, AuditRow row) {
    final isPayment = _report == _Report.payments;
    final id = row[isPayment ? 'member_id' : 'id'];
    final member = _byId(data.members)[id];
    final ledger = data.memberLedgers[id];
    final match = data.paymentMatches[row];
    if (!isPayment && ledger == null)
      return const Text('لا يوجد كشف اشتراكات حالي لهذا السجل.');
    final year = isPayment ? ledgerUnits(row['payment_year']) : _year;
    final months = ledger?.months
        .where((m) => m.amount > 0 && (year == null || m.year == year));
    final receipts = (data.linkedPayments[id] ?? const <AuditRow>[])
        .where((r) => year == null || r['payment_year'] == year)
        .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (isPayment) ...[
        Text(
            'مرجع الدفع: ${_label(row['payment_reference'])} • طريقة الدفع: ${PaymentMethod.labelOf(_label(row['payment_method']))}'),
        if (match != null) ...[
          const Text(
              'توزيع محسوب على أقدم مستحقات سنة الدفعة، وليس قيدًا جديدًا:'),
          for (final entry in match.byPeriod.entries)
            Text(
                '${entry.key ~/ 100}/${(entry.key % 100).toString().padLeft(2, '0')}: ${_n(entry.value)} أوقية'),
        ],
        if (member != null &&
            ledger != null &&
            (year ?? 0) >= subscriptionBaselineYear)
          Text(
              'وضعية المنتسب في سنة الاستحقاق\n${_balance(data.totalsFor(id, year))}'),
      ] else ...[
        Text('تاريخ الانتساب: ${_shortDay(row['joined_on'])}'),
        const SizedBox(height: 8),
        const Text('تفصيل المستحقات',
            style: TextStyle(fontWeight: FontWeight.bold)),
        if (months != null)
          for (final m in months)
            Text(
                '${m.year}/${m.month.toString().padLeft(2, '0')}  •  مستحق ${_n(m.amount)}  •  مسدّد ${_n(m.allocated)}  •  متبقٍّ ${_n(m.remaining)}'),
        const SizedBox(height: 8),
        const Text('سجل الدفعات المرتبطة',
            style: TextStyle(fontWeight: FontWeight.bold)),
        if (receipts.isEmpty) const Text('لا توجد دفعات مرتبطة ضمن النطاق.'),
        for (final receipt in receipts.reversed.take(12))
          Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                  '${_shortDay(receipt['payment_date'])} • استحقاق ${receipt['payment_year']} • اشتراك ${_label(receipt['subscription_amount'])}'
                  '\n${_paymentState(data, receipt, _byId(data.members))}')),
        if (receipts.length > 12)
          Text(
              'تُعرض آخر 12 حركة من ${receipts.length}. بقية الحركات في تقرير الدفعات.'),
      ],
    ]);
  }

  Widget _reports(UnionAuditSnapshot data) {
    final rows = _rows(data);
    final details = _report == _Report.debts ||
        _report == _Report.members ||
        _report == _Report.payments;
    final count = rows.length.clamp(0, _limit).toInt();
    return ListView.builder(
        key: ValueKey(_report),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        itemCount: 1 + count + (count < rows.length || rows.isEmpty ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == 0) return _reportHeader(data, rows);
          if (rows.isEmpty)
            return const Padding(
                padding: EdgeInsets.all(16),
                child: Text('لا توجد سجلات مطابقة للفلاتر.'));
          if (i > count)
            return TextButton(
                onPressed: () => setState(() => _limit += 40),
                child: const Text('عرض المزيد'));
          final item = rows[i - 1];
          if (!details) {
            final grouped =
                _report == _Report.institutions || _report == _Report.districts;
            return Card(
                child: ListTile(
              title: Text(item.label),
              subtitle: Text(item.detail),
              trailing: grouped ? const Icon(Icons.chevron_right) : null,
              onTap: !grouped
                  ? null
                  : () {
                      if (_report == _Report.institutions) {
                        _institution = item.row['id'];
                        _district = item.row['district_id'];
                      } else {
                        _district = item.row['id'];
                        _institution = null;
                      }
                      _open(_Report.debts);
                    },
            ));
          }
          final expanded = identical(_selected, item.row);
          return Card(
              child: Column(children: [
            ListTile(
                title: Text(item.label),
                subtitle: Text(item.detail),
                trailing:
                    Icon(expanded ? Icons.expand_less : Icons.expand_more),
                onTap: () =>
                    setState(() => _selected = expanded ? null : item.row)),
            if (expanded)
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: _rowDetails(data, item.row)),
          ]));
        });
  }

  @override
  Widget build(BuildContext context) {
    final data = _eligible ? _data : null;
    return Scaffold(
      appBar: AppBar(
          title: Text(_tab == 0 ? 'لوحة المراقب العام' : 'التقارير والتحليلات'),
          actions: [
            IconButton(
                onPressed: _loading ? null : _refresh,
                icon: const Icon(Icons.refresh),
                tooltip: 'تحديث السجلات'),
            IconButton(
                onPressed: _logout,
                icon: const Icon(Icons.logout),
                tooltip: 'تسجيل الخروج'),
          ]),
      bottomNavigationBar: data == null
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (v) => setState(() {
                _tab = v;
                _resetRows();
              }),
              destinations: const [
                NavigationDestination(
                    icon: Icon(Icons.dashboard_outlined), label: 'لوحة التحكم'),
                NavigationDestination(
                    icon: Icon(Icons.analytics_outlined), label: 'التقارير'),
              ],
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : data == null
              ? Center(
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Text(
                            'تعذّر تحميل السجلات. تحقّق من الاتصال أو صلاحية المراقب.',
                            textAlign: TextAlign.center),
                        FilledButton(
                            onPressed: _refresh,
                            child: const Text('إعادة المحاولة')),
                      ])))
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: _tab == 0 ? _dashboard(data) : _reports(data)),
    );
  }
}
