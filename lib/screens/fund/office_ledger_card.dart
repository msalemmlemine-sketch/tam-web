import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

class OfficeLedgerCard extends StatefulWidget {
  const OfficeLedgerCard({super.key, required this.year, required this.share});
  final int year;
  final double? share;
  @override
  State<OfficeLedgerCard> createState() => _OfficeLedgerCardState();
}

class _OfficeLedgerCardState extends State<OfficeLedgerCard> {
  late Future<List<Map<String, dynamic>>> _rows = _load();
  bool _busy = false;
  Future<List<Map<String, dynamic>>> _load() async {
    final records = <Map<String, dynamic>>[];
    String? cursor;
    while (true) {
      var query = SupabaseService.client
          .from('office_ledger')
          .select(
            'id,entry_type,amount,reference,proof_reference,recorded_by,confirmed_at,recorded_at',
          )
          .eq('fiscal_year', widget.year);
      if (cursor != null) query = query.gt('id', cursor);
      final page = await query.order('id', ascending: true).limit(200);
      if (page.isEmpty) break;
      records.addAll(page);
      cursor = page.last['id'] as String;
    }
    return records
      ..sort(
        (a, b) =>
            (b['recorded_at'] as String).compareTo(a['recorded_at'] as String),
      );
  }

  late Future<Map<String, dynamic>?> _closed = _loadClose();
  bool get _canCloseYear => widget.year < DateTime.now().toUtc().year;
  Future<Map<String, dynamic>?> _loadClose() async => await SupabaseService
      .client
      .from('office_year_snapshots')
      .select(
          'closed_at,review_note,sent,confirmed,executive_expenses,activity_count')
      .eq('fiscal_year', widget.year)
      .maybeSingle();

  bool get _admin => PermissionService.role == AppRole.administrator;
  bool get _finance => PermissionService.role == AppRole.financeSecretary;
  bool get _record => PermissionService.role == AppRole.organizationSecretary;

  void _refresh() => setState(() {
        _rows = _load();
        if (_canCloseYear) _closed = _loadClose();
      });

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
      if (mounted) _refresh();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'لم تُحفظ العملية. تحقق من الاتصال والصلاحية وعدم تكرار المرجع.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recordEntry(bool transfer) async {
    String amount = '', reference = '', proof = '';
    final key = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(transfer ? 'تسجيل حوالة للتنفيذي' : 'تسجيل مصروف تنفيذي'),
        content: SingleChildScrollView(
          child: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  decoration: const InputDecoration(
                    labelText: 'المبلغ بالأوقية',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (s) => amount = s.trim().replaceAll(',', '.'),
                  validator: (_) =>
                      RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(amount) &&
                              (double.tryParse(amount) ?? 0) > 0
                          ? null
                          : 'أدخل مبلغًا موجبًا بدقتين على الأكثر',
                ),
                TextFormField(
                  decoration: const InputDecoration(labelText: 'مرجع العملية'),
                  maxLength: 120,
                  onChanged: (s) => reference = s.trim(),
                  validator: (_) => reference.isEmpty ? 'المرجع مطلوب' : null,
                ),
                TextFormField(
                  decoration: const InputDecoration(
                    labelText: 'مرجع إثبات التحويل أو الفاتورة',
                  ),
                  maxLength: 400,
                  onChanged: (s) => proof = s.trim(),
                  validator: (_) => proof.isEmpty ? 'مرجع الإثبات مطلوب' : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: const Text('تسجيل'),
          ),
        ],
      ),
    );
    if (accepted == true && mounted) {
      await _run(() async {
        await SupabaseService.client.rpc(
          'record_office_entry',
          params: {
            'p_year': widget.year,
            'p_type': transfer ? 'transfer' : 'executive_expense',
            'p_amount': double.parse(amount),
            'p_reference': reference,
            'p_proof': proof,
          },
        );
      });
    }
  }

  Future<void> _confirm(String id) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الاستلام'),
        content: const Text('أكد فقط بعد مطابقة الحوالة مع إثبات الاستلام.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (accepted == true && mounted) {
      await _run(() async {
        await SupabaseService.client.rpc(
          'confirm_office_transfer',
          params: {'p_id': id},
        );
      });
    }
  }

  Future<void> _closeYear() async {
    String note = '';
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('اعتماد كشف المكتبين لسنة ${widget.year}'),
        content: Form(
            key: formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text(
                  'سيحفظ الخادم نسخة نهائية من مجاميع الحوالات ومصاريف التنفيذي عند الاعتماد. لا يقفل هذا ديون المنتسبين أو يمنع التسجيل اللاحق في السجل الجاري.'),
              TextFormField(
                  maxLength: 400,
                  decoration: const InputDecoration(
                      labelText: 'ملاحظة المطابقة والاعتماد'),
                  onChanged: (v) => note = v.trim(),
                  validator: (_) =>
                      note.isEmpty ? 'ملاحظة المراجعة مطلوبة' : null),
            ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('رجوع')),
          FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) Navigator.pop(ctx, true);
              },
              child: const Text('اعتماد نهائي')),
        ],
      ),
    );
    if (accepted == true && mounted) {
      await _run(() async {
        await SupabaseService.client.rpc('close_office_year',
            params: {'p_year': widget.year, 'p_note': note});
      });
    }
  }

  Widget _closurePanel() {
    if (!_canCloseYear)
      return const Text('يمكن اعتماد كشف المكتبين بعد انتهاء السنة.');
    return FutureBuilder<Map<String, dynamic>?>(
        future: _closed,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done)
            return const LinearProgressIndicator();
          if (snapshot.hasError) return const Text('تعذر تحميل اعتماد السنة.');
          final closed = snapshot.data;
          if (closed == null) {
            return (_admin || _finance)
                ? OutlinedButton(
                    onPressed: _busy ? null : _closeYear,
                    child: const Text('اعتماد كشف المكتبين للسنة'))
                : const Text('لم يُعتمد كشف السنة بعد.');
          }
          final sent = closed['sent'] as num;
          final confirmed = closed['confirmed'] as num;
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('كشف السنة المعتمد (ثابت)',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                    'تاريخ الاعتماد: ${(closed['closed_at'] as String).split('T').first}'),
                Text(
                    'الحوالات: ${_money(sent)} • المؤكدة: ${_money(confirmed)} • المعلقة: ${_money(sent - confirmed)}'),
                Text(
                    'مصاريف التنفيذي: ${_money(closed['executive_expenses'] as num)} • عدد العمليات: ${closed['activity_count']}'),
                Text('ملاحظة المراجعة: ${closed['review_note']}'),
                const Text(
                    'الأرقام الجارية أعلاه قد تتغير بعد الاعتماد. هذا الكشف لا يقفل اشتراكات المنتسبين ولا يحفظ أرصدتهم.'),
              ]);
        });
  }

  String _money(num a) => '${a.toStringAsFixed(2)} أوقية';

  @override
  Widget build(BuildContext context) {
    if (widget.year < 2026 || !(_admin || _finance || _record))
      return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _rows,
          builder: (ctx, snap) {
            if (snap.connectionState != ConnectionState.done)
              return const LinearProgressIndicator();
            if (!snap.hasData)
              return ListTile(
                title: const Text(
                  'سجل الحوالات غير متاح؛ تحقق من الاتصال وتفعيل التحديث على الخادم.',
                ),
                trailing: IconButton(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              );
            final rows = snap.data!;
            final wires = rows.where((r) => r['entry_type'] == 'transfer');
            double sum(Iterable<Map<String, dynamic>> source) => source
                .fold<double>(0, (a, r) => a + (r['amount'] as num).toDouble());
            final sent = sum(wires);
            final confirmed = sum(
              wires.where((r) => r['confirmed_at'] != null),
            );
            final left =
                widget.share == null ? null : widget.share! - confirmed;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'سجل المكتبين · ${widget.year}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  'حصة التحويل المحسوبة: ${widget.share == null ? "غير متاحة" : _money(widget.share!)}',
                ),
                Text('الحوالات المسجّلة: ${_money(sent)}'),
                Text('المؤكد استلامه: ${_money(confirmed)}'),
                Text('قيد تأكيد الاستلام: ${_money(sent - confirmed)}'),
                if (left != null)
                  Text(
                    left >= 0
                        ? 'المتبقي بعد الاستلام المؤكد: ${_money(left)}'
                        : 'زيادة مؤكد استلامها: ${_money(-left)}',
                  ),
                Text(
                  'مصاريف التنفيذي المسجّلة: ${_money(sum(rows.where((r) => r["entry_type"] == "executive_expense")))}',
                ),
                const Text(
                  'الأرقام تخص الحوالات المسجّلة هنا فقط؛ لا تشمل حوالات قديمة غير مدخلة ولا دفعات المنتسبين المباشرة.',
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    if (_admin || _record)
                      OutlinedButton(
                        onPressed: _busy ? null : () => _recordEntry(true),
                        child: const Text('إضافة حوالة'),
                      ),
                    if (_admin || _finance)
                      OutlinedButton(
                        onPressed: _busy ? null : () => _recordEntry(false),
                        child: const Text('إضافة مصروف تنفيذي'),
                      ),
                  ],
                ),
                const Divider(),
                _closurePanel(),
                const Divider(),
                for (final row in rows)
                  ListTile(
                    title: Text(
                      '${row["reference"]} • ${_money(row["amount"] as num)}',
                    ),
                    subtitle: Text(
                      '${row["entry_type"] == "transfer" ? (row["confirmed_at"] == null ? "حوالة قيد التأكيد" : "حوالة مؤكدة") : "مصروف تنفيذي"}\nإثبات: ${row["proof_reference"]}',
                    ),
                    trailing: row['entry_type'] == 'transfer' &&
                            row['confirmed_at'] == null &&
                            (_admin || _finance) &&
                            row['recorded_by'] != SupabaseService.user?.id
                        ? TextButton(
                            onPressed: _busy
                                ? null
                                : () => _confirm(row['id'] as String),
                            child: const Text('تأكيد'),
                          )
                        : null,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
