import 'dart:math' as math;

import 'representative_overview.dart';

class InstitutionTotals {
  final String? name;
  final int members, owing, due, paid, remaining;

  const InstitutionTotals({
    this.name,
    this.members = 0,
    this.owing = 0,
    this.due = 0,
    this.paid = 0,
    this.remaining = 0,
  });

  String get label => name ?? 'مؤسسة غير محددة';
  // Excess and advance payments cannot conceal balances owed by other members.
  double? get coverage =>
      due <= 0 ? null : ((due - remaining) / due).clamp(0.0, 1.0).toDouble();

  InstitutionTotals add(int count, int debtors, int d, int p, int r) =>
      InstitutionTotals(
          name: name,
          members: members + count,
          owing: owing + debtors,
          due: due + d,
          paid: paid + p,
          remaining: remaining + r);
}

class RepresentativeAnalysis {
  final List<InstitutionTotals> institutions;
  final InstitutionTotals total;

  RepresentativeAnalysis._(this.institutions, this.total);

  factory RepresentativeAnalysis.fromSnapshot(RepresentativeOverview snapshot) {
    final grouped = <String?, InstitutionTotals>{};
    var total = const InstitutionTotals();
    for (final member in snapshot.members) {
      final raw = member.institution.trim();
      final institution = snapshot.scope == 'institution'
          ? snapshot.name
          : (raw.isEmpty ? null : raw);
      final owing = member.remaining > 0 ? 1 : 0;
      grouped[institution] =
          (grouped[institution] ?? InstitutionTotals(name: institution))
              .add(1, owing, member.due, member.paid, member.remaining);
      total = total.add(1, owing, member.due, member.paid, member.remaining);
    }
    final sorted = grouped.values.toList()
      ..sort((a, b) {
        final byDebt = b.remaining.compareTo(a.remaining);
        return byDebt != 0 ? byDebt : a.label.compareTo(b.label);
      });
    return RepresentativeAnalysis._(List.unmodifiable(sorted), total);
  }

  static String percent(double? value) => value == null
      ? 'غير قابل للحساب'
      : '${(100 * value).toStringAsFixed(1)}%';

  /// Data-driven local outlier detection. A relative comparison is only shown
  /// when there are enough comparable institutions and members.
  List<String> get findings {
    final notes = <String>[];
    final known = institutions.where((r) => r.name != null).toList();
    final unassigned = institutions.where((r) => r.name == null);
    if (unassigned.isNotEmpty) {
      notes.add('جودة البيانات: ${unassigned.first.members} دون مؤسسة محددة؛ '
          'مدرجون في الإجمالي ومستبعدون من المقارنة.');
    }
    if (total.due <= 0) {
      notes.add('لا توجد مبالغ مستحقة تسمح بقياس نسبة التسديد.');
      return notes;
    }
    if (total.remaining == 0) {
      notes.add('لا يوجد متبقٍ مسجل ضمن النطاق الظاهر.');
    } else if (known.isNotEmpty && known.first.remaining > 0) {
      final high = known.first;
      notes.add('أكبر مبلغ متبقٍ: ${high.label}، ${high.remaining} أوقية '
          '(${percent(high.remaining / total.remaining)} من المتبقي في النطاق).');
    }
    final comparable = known.where((r) => r.coverage != null).toList()
      ..sort((a, b) => b.coverage!.compareTo(a.coverage!));
    if (comparable.length < 2) {
      notes.add('لا توجد مؤسستان بمستحقات قابلة للمقارنة في هذا النطاق.');
      return notes;
    }
    final top = comparable.first.coverage!;
    final bottom = comparable.last.coverage!;
    String tied(double rate) {
      final labels = comparable
          .where((r) => r.coverage == rate)
          .map((r) => r.label)
          .toList();
      final short = labels.take(5).join('، ');
      return labels.length > 5 ? '$short و${labels.length - 5} أخرى' : short;
    }

    if (top == bottom) {
      notes.add(
          'نسبة التسديد متساوية في المؤسسات القابلة للمقارنة: ${percent(top)}.');
    } else {
      notes.add('أعلى نسبة تسديد: ${tied(top)}، ${percent(top)}.');
      notes.add('أدنى نسبة تسديد: ${tied(bottom)}، ${percent(bottom)}.');
    }

    final eligible = comparable.where((r) => r.members >= 3).toList();
    if (eligible.length >= 5) {
      final values = eligible.map((r) => r.coverage!).toList();
      final median = _median(values);
      final mad = _median(values.map((v) => (v - median).abs()).toList());
      final threshold = math.max(0.15, 3 * 1.4826 * mad);
      final outliers = eligible
          .where((r) => r.remaining > 0 && median - r.coverage! >= threshold)
          .toList()
        ..sort((a, b) => b.remaining.compareTo(a.remaining));
      if (outliers.isNotEmpty) {
        final flagged = outliers
            .take(5)
            .map((r) => '${r.label} (${percent(r.coverage)})')
            .join('، ');
        notes.add('فجوة تسديد ملحوظة مقارنة بوسيط المؤسسات '
            '(${percent(median)}): $flagged'
            '${outliers.length > 5 ? ' وغيرها' : ''}. '
            'يُقترح مراجعة قيود الدفعات وتواريخ الانتساب قبل تفسير السبب.');
      }
    }
    return notes;
  }

  static double _median(List<double> values) {
    values.sort();
    final middle = values.length ~/ 2;
    return values.length.isOdd
        ? values[middle]
        : (values[middle - 1] + values[middle]) / 2;
  }

  static const metricNote = 'نسبة التسديد = (المستحق ناقص المتبقي) ÷ المستحق. '
      'تقيس تغطية المستحقات المسجلة، ولا تقيس الالتزام بمواعيد الدفع.';
}
