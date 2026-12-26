import 'package:flutter/material.dart';

import '../../services/dues_adjustment_service.dart';

Future<String?> _confirmReason(
  BuildContext context,
  String title,
  String summary,
) async {
  final controller = TextEditingController();
  try {
    return await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(summary),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  onChanged: (_) => setState(() {}),
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 250,
                  decoration: const InputDecoration(
                    labelText: 'السبب / مرجع القرار',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('تراجع'),
            ),
            FilledButton(
              onPressed: controller.text.trim().length < 5
                  ? null
                  : () => Navigator.pop(context, controller.text.trim()),
              child: const Text('تأكيد وحفظ'),
            ),
          ],
        ),
      ),
    );
  } finally {
    controller.dispose();
  }
}

class MemberDebtAdjustmentScreen extends StatefulWidget {
  final int memberId;
  final String memberName;
  const MemberDebtAdjustmentScreen({
    super.key,
    required this.memberId,
    required this.memberName,
  });
  @override
  State<MemberDebtAdjustmentScreen> createState() =>
      _MemberDebtAdjustmentScreenState();
}

class _MemberDebtAdjustmentScreenState
    extends State<MemberDebtAdjustmentScreen> {
  final _service = DuesAdjustmentService();
  int _year = DateTime.now().year, _month = 0;
  Map<String, dynamic>? _preview;
  String? _key, _error;
  bool _busy = false;
  Future<void> _load() async {
    setState(() {
      _busy = true;
      _preview = null;
      _error = null;
    });
    try {
      final key = await _service.memberKey(widget.memberId);
      final result = await _service.preview(key, _year, _month);
      if (mounted)
        setState(() {
          _key = key;
          _preview = result;
        });
    } catch (e) {
      if (mounted) setState(() => _error = DuesAdjustmentService.readable(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _waive() async {
    final preview = _preview, key = _key;
    if (preview == null || key == null || _busy) return;
    final debt = preview['remaining'] as num;
    if (debt <= 0) return;
    final reason = await _confirmReason(
      context,
      'تأكيد الإعفاء من الدين',
      'المنتسب: ${widget.memberName}\nالفترة: $_year / ${_month == 0 ? 'كل الأشهر المستحقة' : _month}\nالدين الذي سيُعفى منه: $debt أوقية. لن يُحذف أي دفع أو يغيّر رصيد الصندوق. ستسجل العملية في سجل التدقيق.',
    );
    if (reason == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _service.waive(
        key,
        _year,
        _month,
        preview['revision'] as String,
        reason,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم إعفاء ${result['waived']} أوقية من الدين')),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          _preview = null;
          _error = DuesAdjustmentService.readable(e);
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('إدارة دين الاشتراكات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.memberName,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          const Text(
            'إعفاء الجزء غير المسدّد من الاستحقاق فقط، دون حذف الدفعات. يشترط قرار مبرر وحساب مدير النظام المتصل بالسحابة.',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            value: _year,
            decoration: const InputDecoration(labelText: 'سنة الاستحقاق'),
            items: [
              for (var y = 2026; y <= DateTime.now().year; y++)
                DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: _busy
                ? null
                : (y) {
                    if (y != null)
                      setState(() {
                        _year = y;
                        _month = 0;
                        _preview = null;
                      });
                  },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            key: ValueKey(_year),
            value: _month,
            decoration: const InputDecoration(labelText: 'الفترة'),
            items: [
              const DropdownMenuItem(
                value: 0,
                child: Text('جميع أشهر السنة المستحقة'),
              ),
              for (
                var m = 1;
                m <= (_year == DateTime.now().year ? DateTime.now().month : 12);
                m++
              )
                DropdownMenuItem(value: m, child: Text('شهر $m')),
            ],
            onChanged: _busy
                ? null
                : (m) {
                    if (m != null)
                      setState(() {
                        _month = m;
                        _preview = null;
                      });
                  },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.calculate_outlined),
            label: const Text('معاينة الدين من السحابة'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_preview != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'الدين المتبقي: ${_preview!['remaining']} أوقية',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            for (final row in (_preview!['lines'] as List))
              ListTile(
                title: Text('شهر ${row['month']}'),
                subtitle: Text('مستحق ${row['due']} · مسدّد ${row['paid']}'),
                trailing: Text('متبقٍ ${row['remaining']}'),
              ),
            FilledButton.icon(
              onPressed: _busy || (_preview!['remaining'] as num) <= 0
                  ? null
                  : _waive,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('إعفاء الدين المتبقي'),
            ),
          ],
        ],
      ),
    ),
  );
}

class MonthlyRateScreen extends StatefulWidget {
  const MonthlyRateScreen({super.key});
  @override
  State<MonthlyRateScreen> createState() => _MonthlyRateScreenState();
}

class _MonthlyRateScreenState extends State<MonthlyRateScreen> {
  final _service = DuesAdjustmentService();
  final _amount = TextEditingController();
  Map<String, dynamic>? _policy;
  late DateTime _effective;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _effective = DateTime(now.year, now.month + 1);
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _service.rate();
      if (mounted)
        setState(() {
          _policy = result;
        });
    } catch (e) {
      if (mounted) setState(() => _error = DuesAdjustmentService.readable(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() async {
    final now = DateTime.now(),
        first = DateTime(DateTime.now().year, DateTime.now().month + 1);
    final result = await showDatePicker(
      context: context,
      initialDate: _effective,
      firstDate: first,
      lastDate: DateTime(now.year, now.month + 25),
      helpText: 'اختر شهر سريان المبلغ الجديد',
    );
    if (result != null && mounted)
      setState(() => _effective = DateTime(result.year, result.month));
  }

  Future<void> _save() async {
    final newAmount = int.tryParse(_amount.text.trim());
    final old = _policy?['monthly_rate'];
    if (newAmount == null ||
        newAmount < 0 ||
        newAmount > 5000000 ||
        old is! num ||
        newAmount == old) {
      setState(() => _error = 'أدخل مبلغاً صحيحاً جديداً.');
      return;
    }
    final month =
        '${_effective.year}/${_effective.month.toString().padLeft(2, '0')}';
    final reason = await _confirmReason(
      context,
      'اعتماد مبلغ الاشتراك الشهري',
      'المعدل الافتراضي السابق: $old أوقية\nالجديد: $newAmount أوقية\nيسري من الشهر $month. لن يغيّر أي استحقاق سابق أو دفعة مسجلة. تبقى الاستثناءات الفردية والفئات السنوية المعتمدة كما هي.',
    );
    if (reason == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.changeRate(_effective, newAmount, old, reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم اعتماد مبلغ الاشتراك الجديد للفترات المستقبلية.'),
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = DuesAdjustmentService.readable(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('مبلغ الاشتراك الشهري'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'يطبق التعديل على المعدل العام للفترات المستقبلية فقط. لا تُعدّل الاستحقاقات السابقة أو المبالغ المدفوعة.',
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_policy != null) ...[
            Card(
              child: ListTile(
                title: const Text('المبلغ الافتراضي المعتمد'),
                trailing: Text('${_policy!['monthly_rate']} أوقية'),
              ),
            ),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'المبلغ الشهري الجديد بالأوقية',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.date_range),
              label: Text(
                'يسري ابتداء من ${_effective.year}/${_effective.month.toString().padLeft(2, '0')}',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('مراجعة واعتماد المبلغ'),
            ),
          ],
        ],
      ),
    ),
  );
}
