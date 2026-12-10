import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';

import '../../models/app_role.dart';
import '../../models/fund_year_summary.dart';
import '../../models/regional_expense.dart';
import '../../repositories/fund_repository.dart';
import '../../services/export_service.dart';
import '../../services/fund_service.dart';
import '../../services/permission_service.dart';
import 'office_ledger_card.dart';

class FundScreen extends StatefulWidget {
  const FundScreen({super.key, this.refreshVersion = 0});
  final int refreshVersion;

  @override
  State<FundScreen> createState() => _FundScreenState();
}

class _FundScreenState extends State<FundScreen> {
  final _fundService = FundService();
  final _fundRepo = FundRepository();
  final _exportService = ExportService();

  static const _monthNames = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  int _year = DateTime.now().year;
  late Future<FundDetailedReport> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant FundScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshVersion != widget.refreshVersion) _future = _load();
  }

  Future<FundDetailedReport> _load() =>
      _fundService.detailedReportForYear(_year);

  void _changeYear(int delta) {
    setState(() {
      _year += delta;
      _future = _load();
    });
  }

  Future<void> _editExpense({RegionalExpense? existing}) async {
    final amountCtrl = TextEditingController(
      text: existing == null ? '' : existing.amount.toStringAsFixed(0),
    );
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    String category = existing?.category ?? kExpenseCategories.first;
    DateTime date = existing != null
        ? DateTime.parse(existing.expenseDate)
        : DateTime(_year, DateTime.now().month, DateTime.now().day);

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: StatefulBuilder(
          builder: (context, setSheetState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                existing == null ? 'إضافة مصروف — سنة $_year' : 'تعديل مصروف',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'المبلغ (أوقية)'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: category,
                decoration: const InputDecoration(labelText: 'الفئة'),
                items: kExpenseCategories
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setSheetState(() => category = v ?? category),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: descCtrl,
                decoration: const InputDecoration(labelText: 'الوصف'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  'التاريخ: ${date.toIso8601String().substring(0, 10)}',
                ),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: date,
                    firstDate: DateTime(2015),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setSheetState(() => date = picked);
                },
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () async {
                  final amount = double.tryParse(amountCtrl.text) ?? 0.0;
                  if (amount <= 0) return;
                  final expense = RegionalExpense(
                    id: existing?.id,
                    expenseDate: date.toIso8601String().substring(0, 10),
                    amount: amount,
                    category: category,
                    description: descCtrl.text.trim(),
                    createdAt:
                        existing?.createdAt ?? DateTime.now().toIso8601String(),
                  );
                  if (existing == null) {
                    await _fundRepo.addExpense(expense);
                  } else {
                    await _fundRepo.updateExpense(expense);
                  }
                  if (context.mounted) Navigator.of(context).pop(true);
                },
                child: Text(existing == null ? 'حفظ المصروف' : 'حفظ التعديلات'),
              ),
            ],
          ),
        ),
      ),
    );

    if (saved == true) setState(() => _future = _load());
  }

  Future<void> _deleteExpense(RegionalExpense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف المصروف؟'),
        content: Text(
          'سيُحذف مصروف "${e.description ?? e.category}" بمبلغ ${e.amount.toStringAsFixed(0)} أوقية نهائيًا.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _fundRepo.deleteExpense(e.id!);
      if (mounted) setState(() => _future = _load());
    }
  }

  Future<void> _setOpeningBalance() async {
    final existing = await _fundRepo.openingOverrideForYear(_year);
    final amountCtrl = TextEditingController(
      text: existing == null ? '' : existing.toStringAsFixed(0),
    );
    final notesCtrl = TextEditingController();

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الرصيد الافتتاحي اليدوي — سنة $_year',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            const Text(
              'يُستخدم كنقطة انطلاق لهذه السنة بدل الاعتماد على الرصيد المرحَّل من السنة السابقة.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              decoration: const InputDecoration(labelText: 'المبلغ (أوقية)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: notesCtrl,
              decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () async {
                final amount = double.tryParse(amountCtrl.text);
                if (amount == null) return;
                await _fundRepo.setOpeningOverride(
                  _year,
                  amount,
                  DateTime.now().toIso8601String(),
                  notes: notesCtrl.text.trim().isEmpty
                      ? null
                      : notesCtrl.text.trim(),
                );
                if (context.mounted) Navigator.of(context).pop(true);
              },
              child: const Text('حفظ الرصيد الافتتاحي'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) setState(() => _future = _load());
  }

  String _money(double value) {
    final rounded = value.toStringAsFixed(2);
    return rounded.endsWith('.00')
        ? rounded.substring(0, rounded.length - 3)
        : rounded;
  }

  Future<void> _export(FundDetailedReport r) async {
    final reportYear = r.summary.year;
    final offices = r.offices;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('تقرير شامل (PDF) — شهري + فئات + سنوات'),
              onTap: () => Navigator.pop(ctx, 'pdf'),
            ),
            ListTile(
              leading: const Icon(Icons.table_chart_outlined),
              title: const Text('قائمة المصاريف (CSV)'),
              onTap: () => Navigator.pop(ctx, 'csv'),
            ),
          ],
        ),
      ),
    );
    if (choice == null) return;

    if (choice == 'csv') {
      await _exportService.exportCsv(
        fileName: 'مصاريف_الصندوق_$reportYear.csv',
        headers: ['التاريخ', 'الفئة', 'الوصف', 'المبلغ'],
        rows: r.expenses
            .map(
              (e) => [
                e.expenseDate,
                e.category,
                e.description ?? '',
                e.amount.toStringAsFixed(0),
              ],
            )
            .toList(),
        totalsRow: ['', '', 'الإجمالي', _money(r.summary.expenses)],
      );
      return;
    }

    final monthRows = [
      for (var m = 1; m <= 12; m++)
        [
          _monthNames[m - 1],
          (r.monthlyIncome[m] ?? 0).toStringAsFixed(0),
          (r.monthlyExpenses[m] ?? 0).toStringAsFixed(0),
          ((r.monthlyIncome[m] ?? 0) - (r.monthlyExpenses[m] ?? 0))
              .toStringAsFixed(0),
        ],
    ];
    final totalIncome = r.monthlyIncome.values.fold<double>(0, (a, b) => a + b);
    final totalExpenses = r.monthlyExpenses.values.fold<double>(
      0,
      (a, b) => a + b,
    );

    final categoryRows = r.categoryBreakdown.entries
        .map(
          (e) => [
            e.key,
            e.value.toStringAsFixed(0),
            r.summary.expenses > 0
                ? '${(e.value * 100 / r.summary.expenses).toStringAsFixed(1)}%'
                : '0%',
          ],
        )
        .toList();

    final yearsRows = r.yearsChain
        .map(
          (y) => [
            '${y.year}',
            y.openingBalance.toStringAsFixed(0),
            y.income.toStringAsFixed(0),
            y.expenses.toStringAsFixed(0),
            y.closingBalance.toStringAsFixed(0),
          ],
        )
        .toList();

    final expenseRows = r.expenses
        .map(
          (e) => [
            e.expenseDate,
            e.category,
            e.description ?? '',
            e.amount.toStringAsFixed(0),
          ],
        )
        .toList();

    await _exportService.exportPdfReport(
      fileName: 'تقرير_الصندوق_$reportYear.pdf',
      title: 'التقرير المالي التحليلي للصندوق — سنة $reportYear',
      cards: [
        ReportSummaryCard(
          title: 'الرصيد الافتتاحي',
          value: '${_money(r.summary.openingBalance)} أ.م',
          subtitle: r.summary.openingIsManualOverride
              ? 'مُدخَل يدويًا'
              : reportYear == 2026
              ? 'بداية الحسابات الجديدة (الأرشيف منفصل)'
              : 'مرحَّل من ${reportYear - 1}',
        ),
        ReportSummaryCard(
          title: 'حصة الجهوي المحتسبة',
          value: '${_money(r.summary.income)} أ.م',
          accentColor: PdfColors.green700,
        ),
        ReportSummaryCard(
          title: 'المصاريف',
          value: '${_money(r.summary.expenses)} أ.م',
          accentColor: PdfColors.red700,
        ),
        ReportSummaryCard(
          title: 'الرصيد الدفتري الجهوي',
          value: '${_money(r.summary.closingBalance)} أ.م',
          accentColor: PdfColors.teal900,
        ),
      ],
      sections: [
        ReportTableSection(
          title: 'تركيبة مداخيل الاشتراكات',
          headers: ['البند', 'المبلغ'],
          rows: [
            [
              'إجمالي الاشتراكات المُحصَّلة',
              r.totalCollected.toStringAsFixed(0),
            ],
            ['دفعات مسجّلة مباشرة للتنفيذي', _money(offices.directToExecutive)],
            [
              'الخاضع للتوزيع (جهوي/تنفيذي)',
              _money(offices.eligibleForDistribution),
            ],
            ['حصة الجهوي المحتسبة', _money(offices.regionalCalculatedShare)],
            [
              'حصة التنفيذي المحتسبة من التوزيع',
              _money(offices.executiveCalculatedShare),
            ],
            [
              'إجمالي حصة التنفيذي (المباشر والتوزيع)',
              _money(offices.executiveTotalShare),
            ],
            [
              'المتبقي تحويله للتنفيذي',
              'راجع سجل المكتبين؛ هذا الكشف لا يشمل الحوالات',
            ],
            ['رصيد الجهوي', 'رصيد دفتري محسوب وليس رصيدًا نقديًا مؤكدًا'],
            if (!offices.hasReconciledSplit)
              ['نسب التوزيع', 'النسب غير متطابقة مع توزيع كامل بنسبة 100٪'],
          ],
        ),
        ReportTableSection(
          title: 'التفصيل الشهري لسنة $reportYear',
          headers: ['الشهر', 'مداخيل', 'مصاريف', 'الصافي'],
          rows: monthRows,
          totalsRow: [
            'الإجمالي',
            totalIncome.toStringAsFixed(0),
            totalExpenses.toStringAsFixed(0),
            (totalIncome - totalExpenses).toStringAsFixed(0),
          ],
        ),
        if (categoryRows.isNotEmpty)
          ReportTableSection(
            title: 'توزيع المصاريف حسب الفئة',
            headers: ['الفئة', 'المبلغ', 'النسبة'],
            rows: categoryRows,
          ),
        ReportTableSection(
          title: 'الاتجاه عبر السنوات',
          headers: ['السنة', 'افتتاحي', 'مداخيل', 'مصاريف', 'ختامي'],
          rows: yearsRows,
        ),
        if (expenseRows.isNotEmpty)
          ReportTableSection(
            title: 'تفاصيل مصاريف سنة $reportYear',
            headers: ['التاريخ', 'الفئة', 'الوصف', 'المبلغ'],
            rows: expenseRows,
            totalsRow: ['', '', 'الإجمالي', _money(r.summary.expenses)],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الصندوق — تقرير تحليلي'),
        actions: [
          if (PermissionService.can(Permission.exportLists) ||
              PermissionService.can(Permission.manageFund))
            FutureBuilder<FundDetailedReport>(
              future: _future,
              builder: (context, snapshot) => IconButton(
                tooltip: 'تصدير',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed:
                    snapshot.connectionState == ConnectionState.done &&
                        snapshot.hasData
                    ? () => _export(snapshot.data!)
                    : null,
              ),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _changeYear(-1),
                icon: const Icon(Icons.chevron_right),
              ),
              Text(
                'سنة $_year',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              IconButton(
                onPressed: () => _changeYear(1),
                icon: const Icon(Icons.chevron_left),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: PermissionService.can(Permission.manageFund)
          ? FloatingActionButton.extended(
              onPressed: () => _editExpense(),
              icon: const Icon(Icons.remove_circle_outline),
              label: const Text('مصروف جديد'),
            )
          : null,
      body: FutureBuilder<FundDetailedReport>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('تعذّر تحميل وضع الصندوق. أعد المحاولة'),
              ),
            );
          }
          if (snapshot.connectionState != ConnectionState.done ||
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final r = snapshot.data!;
          final offices = r.offices;
          final s = r.summary;
          final canManage = PermissionService.can(Permission.manageFund);

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              _sectionCard(context, 'المكتب التنفيذي', [
                _line(
                  'حصة التنفيذي من التوزيع',
                  offices.executiveCalculatedShare,
                ),
                _line(
                  'دفعات مباشرة مسجّلة للتنفيذي',
                  offices.directToExecutive,
                ),
                _line(
                  'إجمالي الحصة (التوزيع والمباشر)',
                  offices.executiveTotalShare,
                  bold: true,
                ),
                const SizedBox(height: 6),
                const Text('الحصة ليست رصيدًا نقديًا أو دينًا مثبتًا.'),
              ]),
              const SizedBox(height: 12),
              OfficeLedgerCard(
                key: ValueKey(_year),
                year: _year,
                share: offices.hasReconciledSplit
                    ? offices.executiveCalculatedShare
                    : null,
              ),
              _sectionCard(context, 'المكتب الجهوي', [
                _line(
                  'الرصيد الافتتاحي',
                  s.openingBalance,
                  note: s.openingIsManualOverride
                      ? '(مُدخَل يدويًا)'
                      : s.year == 2026
                      ? '(بداية جديدة؛ الأرشيف منفصل)'
                      : '(مرحَّل من ${s.year - 1})',
                  onEdit: canManage ? _setOpeningBalance : null,
                ),
                _line('+ حصة الجهوي المحتسبة', offices.regionalCalculatedShare),
                _line('− المصاريف المسجّلة', offices.regionalRecordedExpenses),
                const Divider(),
                _line(
                  '= الرصيد الدفتري الجهوي',
                  offices.regionalBookBalance,
                  bold: true,
                ),
                const Text(
                  'هذا الرصيد محسوب، ولا يؤكد النقد أو الرصيد البنكي المتاح.',
                ),
              ]),
              if (!offices.hasReconciledSplit) ...[
                const SizedBox(height: 8),
                const Text(
                  'تنبيه: نسبتا التوزيع لا تمثلان توزيعًا كاملًا بنسبة 100٪.',
                ),
              ],
              const SizedBox(height: 12),
              _sectionCard(context, 'تركيبة مداخيل الاشتراكات', [
                _line('إجمالي الاشتراكات المُحصَّلة', r.totalCollected),
                _line(
                  'الخاضع للتوزيع بين المكتبين',
                  offices.eligibleForDistribution,
                ),
                Text(
                  'نسب الحساب الحالية: التنفيذي ${offices.executiveSharePercent}%، '
                  'الجهوي ${offices.regionalSharePercent}%. لا تشمل رسوم البطاقات.',
                ),
              ]),
              const SizedBox(height: 12),
              _sectionCard(context, 'التفصيل الشهري لسنة $_year', [
                _monthlyHeader(),
                for (var m = 1; m <= 12; m++)
                  _monthlyRow(
                    m,
                    r.monthlyIncome[m] ?? 0,
                    r.monthlyExpenses[m] ?? 0,
                  ),
                const Divider(),
                _monthlyRow(
                  null,
                  r.monthlyIncome.values.fold(0, (a, b) => a + b),
                  r.monthlyExpenses.values.fold(0, (a, b) => a + b),
                  bold: true,
                ),
              ]),
              const SizedBox(height: 12),
              _sectionCard(context, 'توزيع المصاريف حسب الفئة', [
                if (r.categoryBreakdown.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('لا توجد مصاريف مسجَّلة لهذه السنة'),
                  )
                else
                  ...r.categoryBreakdown.entries.map(
                    (e) => _categoryBar(context, e.key, e.value, s.expenses),
                  ),
              ]),
              const SizedBox(height: 12),
              _sectionCard(context, 'الاتجاه عبر السنوات', [
                _yearsTableHeader(),
                for (final y in r.yearsChain)
                  _yearsRow(y, highlighted: y.year == _year),
              ]),
              const SizedBox(height: 12),
              Text(
                'مصاريف سنة $_year',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              if (r.expenses.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('لا توجد مصاريف مسجَّلة'),
                )
              else
                ...r.expenses.map(
                  (e) => Card(
                    child: ListTile(
                      title: Text(
                        e.description?.isNotEmpty == true
                            ? e.description!
                            : e.category,
                      ),
                      subtitle: Text('${e.category} — ${e.expenseDate}'),
                      trailing: canManage
                          ? PopupMenuButton<String>(
                              onSelected: (v) => v == 'edit'
                                  ? _editExpense(existing: e)
                                  : _deleteExpense(e),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text('تعديل'),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text('حذف'),
                                ),
                              ],
                            )
                          : null,
                      leading: Text(
                        '${e.amount.toStringAsFixed(0)}\nأوقية',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _sectionCard(
    BuildContext context,
    String title,
    List<Widget> children,
  ) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );

  Widget _monthlyHeader() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          flex: 2,
          child: Text(
            'الشهر',
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'مداخيل',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'مصاريف',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'الصافي',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
      ],
    ),
  );

  Widget _monthlyRow(
    int? month,
    double income,
    double expenses, {
    bool bold = false,
  }) {
    final net = income - expenses;
    final style = TextStyle(fontWeight: bold ? FontWeight.bold : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              month == null ? 'الإجمالي' : _monthNames[month - 1],
              style: style,
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              income.toStringAsFixed(0),
              textAlign: TextAlign.center,
              style: style,
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              expenses.toStringAsFixed(0),
              textAlign: TextAlign.center,
              style: style,
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              net.toStringAsFixed(0),
              textAlign: TextAlign.center,
              style: style.copyWith(
                color: net < 0 ? Colors.red.shade700 : Colors.green.shade700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _categoryBar(
    BuildContext context,
    String category,
    double amount,
    double totalExpenses,
  ) {
    final pct = totalExpenses > 0 ? amount * 100 / totalExpenses : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(category),
              Text(
                '${amount.toStringAsFixed(0)} أوقية (${pct.toStringAsFixed(0)}%)',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: pct / 100,
              minHeight: 7,
              backgroundColor: Colors.grey.shade200,
            ),
          ),
        ],
      ),
    );
  }

  Widget _yearsTableHeader() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          flex: 2,
          child: Text(
            'السنة',
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'افتتاحي',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'مداخيل',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'مصاريف',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            'ختامي',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
          ),
        ),
      ],
    ),
  );

  Widget _yearsRow(FundYearSummary y, {bool highlighted = false}) => Container(
    color: highlighted ? Colors.teal.withValues(alpha: 0.08) : null,
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          flex: 2,
          child: Text(
            '${y.year}',
            style: TextStyle(fontWeight: highlighted ? FontWeight.bold : null),
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            y.openingBalance.toStringAsFixed(0),
            textAlign: TextAlign.center,
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(y.income.toStringAsFixed(0), textAlign: TextAlign.center),
        ),
        Expanded(
          flex: 3,
          child: Text(
            y.expenses.toStringAsFixed(0),
            textAlign: TextAlign.center,
          ),
        ),
        Expanded(
          flex: 3,
          child: Text(
            y.closingBalance.toStringAsFixed(0),
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: highlighted ? FontWeight.bold : null),
          ),
        ),
      ],
    ),
  );

  Widget _line(
    String label,
    double value, {
    String? note,
    bool bold = false,
    VoidCallback? onEdit,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(fontWeight: bold ? FontWeight.bold : null),
              ),
              if (note != null) ...[
                const SizedBox(width: 6),
                Text(
                  note,
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
              if (onEdit != null) ...[
                const SizedBox(width: 2),
                InkWell(
                  onTap: onEdit,
                  borderRadius: BorderRadius.circular(20),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.edit_outlined,
                      size: 15,
                      color: Colors.grey,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          '${_money(value)} أوقية',
          style: TextStyle(fontWeight: bold ? FontWeight.bold : null),
        ),
      ],
    ),
  );
}
