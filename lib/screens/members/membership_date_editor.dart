import 'package:flutter/material.dart';

import '../../models/member.dart';
import '../../repositories/member_repository.dart';

Future<bool> editMembershipDate(BuildContext context, Member member) async {
  final today = DateTime.now();
  final previous = DateTime.tryParse(member.joinedOn ?? '');
  final date = await showDatePicker(
    context: context,
    initialDate:
        previous != null && !previous.isAfter(today) && previous.year >= 1990
            ? previous
            : today,
    firstDate: DateTime(1990),
    lastDate: today,
    initialEntryMode: DatePickerEntryMode.input,
    helpText: 'تاريخ الانتساب الفعلي',
    confirmText: 'حفظ التاريخ',
    cancelText: 'إلغاء',
  );
  if (date == null || !context.mounted) return false;
  try {
    await MemberRepository().updateJoinedOn(member.id!, date);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تم حفظ تاريخ الانتساب محليًا. ستتم مزامنته مع اتصال الإنترنت.',
          ),
        ),
      );
    }
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تعذر حفظ تاريخ الانتساب. تحقق من الصلاحيات وأعد المحاولة.',
          ),
        ),
      );
    }
    return false;
  }
}
