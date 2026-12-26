import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/main.dart';

void main() {
  testWidgets('pending cloud initialization paints feedback and gates login', (tester) async {
    final pending = Completer<void>();
    await tester.pumpWidget(MaterialApp(home: CloudStartupGate(
      initialize: () => pending.future, child: const Text('authenticated entry'),
    )));
    await tester.pump();
    expect(find.text('authenticated entry'), findsNothing);
    expect(find.textContaining('جارٍ تهيئة الاتصال'), findsOneWidget);
    await tester.pump(const Duration(seconds: 25));
    expect(find.textContaining('الاتصال يستغرق'), findsOneWidget);
    expect(find.text('authenticated entry'), findsNothing);
    pending.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('authenticated entry'), findsOneWidget);
  });
  testWidgets('cloud failure cannot open auth and can retry', (tester) async {
    final first = Completer<void>();
    final second = Completer<void>();
    var tries = 0;
    await tester.pumpWidget(MaterialApp(home: CloudStartupGate(
      initialize: () => ++tries == 1 ? first.future : second.future,
      child: const Text('authenticated entry'),
    )));
    await tester.pump(const Duration(milliseconds: 10));
    expect(tries, 1);
    first.completeError(StateError('test'));
    await tester.pump();
    await tester.pump();
    expect(find.text('authenticated entry'), findsNothing);
    expect(find.textContaining('تعذّر تهيئة'), findsOneWidget);
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pump(const Duration(milliseconds: 10));
    expect(tries, 2);
    second.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('authenticated entry'), findsOneWidget);
  });
}
