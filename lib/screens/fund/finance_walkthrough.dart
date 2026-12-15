import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../services/permission_service.dart';
import '../reports/reports_screen.dart';
import '../subscriptions/statement_preview_screen.dart';
import 'fund_screen.dart';

class FinanceWalkthroughTile extends StatelessWidget {
  const FinanceWalkthroughTile({super.key});

  static bool get _eligible {
    final user = PermissionService.currentUser;
    return user != null &&
        user.isActive &&
        !user.mustChangePassword &&
        (user.role == AppRole.financeSecretary ||
            user.role == AppRole.administrator);
  }

  @override
  Widget build(BuildContext context) => !_eligible
      ? const SizedBox.shrink()
      : Card(
          child: ListTile(
            leading: const Icon(Icons.school_outlined),
            title: const Text('جولة أمين المالية'),
            subtitle: const Text('من تسجيل الدفعة إلى مراجعة التقرير'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const _FinanceWalkthrough(),
              ),
            ),
          ),
        );
}

class _FinanceWalkthrough extends StatefulWidget {
  const _FinanceWalkthrough();

  @override
  State<_FinanceWalkthrough> createState() => _FinanceWalkthroughState();
}

class _FinanceWalkthroughState extends State<_FinanceWalkthrough> {
  int _current = 0;
  static const _steps = [
    (
      'سجّل الدفعة عن فترة الاستحقاق الصحيحة',
      'اختر المنتسب وتأكد من تاريخ القبض الفعلي. إذا كان المبلغ يسدد دينًا قديمًا، حدّد سنة الاستحقاق دون تغيير تاريخ القبض. راجع المرجع قبل الحفظ.',
    ),
    (
      'طابق مرجع التحويل',
      'افتح معاينة كشف التحويلات. افحص الجهة والمرجع والمبلغ والتاريخ؛ المطابقة لا تُنشئ دفعة تلقائيًا. حلّ التعارض قبل تسجيل أي مبلغ جديد.',
    ),
    (
      'راجع الديون والمدفوعات',
      'قارن المستحق والمدفوع والمتبقي حسب الفترة والمؤسسة. لا تُلحق دفعات الأرشيف بسنة الاستحقاق الحالية، وراجع المدفوعات غير الموزعة.',
    ),
    (
      'حضّر الإقفال بعد المراجعة',
      'راجع الإيصالات والطابور المعلّق وأرصدة الصناديق أولًا. لا تُقفل الفترة قبل مطابقة الكشف؛ يحتاج طلب الإقفال اعتمادًا مستقلًا.',
    ),
  ];

  Widget? _destination(int i) => switch (i) {
    1 when StatementPreviewScreen.allowed => const StatementPreviewScreen(),
    2 when PermissionService.can(Permission.viewReports) =>
      const ReportsScreen(),
    3 when PermissionService.can(Permission.viewReports) => const FundScreen(),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    if (!FinanceWalkthroughTile._eligible) {
      return const Scaffold(
        body: Center(child: Text('هذه الجولة مخصّصة للحساب المالي.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('جولة أمين المالية')),
      body: Stepper(
        currentStep: _current,
        onStepTapped: (index) => setState(() => _current = index),
        onStepContinue: () {
          if (_current < _steps.length - 1) {
            setState(() => _current++);
          } else {
            Navigator.maybePop(context);
          }
        },
        onStepCancel: _current == 0 ? null : () => setState(() => _current--),
        controlsBuilder: (context, details) => Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: details.onStepContinue,
              child: Text(
                _current == _steps.length - 1 ? 'إنهاء الجولة' : 'التالي',
              ),
            ),
            if (_current > 0)
              TextButton(
                onPressed: details.onStepCancel,
                child: const Text('السابق'),
              ),
            if (_destination(_current) case final destination?)
              TextButton(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => destination)),
                child: const Text('افتح القسم'),
              ),
          ],
        ),
        steps: [
          for (var i = 0; i < _steps.length; i++)
            Step(
              title: Text(_steps[i].$1),
              content: Text(_steps[i].$2),
              isActive: i == _current,
            ),
        ],
      ),
    );
  }
}
