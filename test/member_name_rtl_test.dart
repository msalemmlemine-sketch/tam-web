import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/screens/members/member_name.dart';

void main() {
  testWidgets('Arabic member name glyphs are physically right of trailing data',
      (
    tester,
  ) async {
    const name = 'محمد الأمين ولد أحمد';
    const trailing = 'MRU 250';
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.ltr,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: MemberNameTile(name: name, trailing: Text(trailing)),
              ),
            ),
          ),
        ),
      ),
    );
    final nameFinder = find.text(name);
    final paragraph = tester.renderObject<RenderParagraph>(nameFinder);
    final glyphs = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    final glyphX = paragraph.localToGlobal(Offset(glyphs.first.right, 0)).dx;
    expect(Directionality.of(tester.element(nameFinder)), TextDirection.rtl);
    expect(tester.widget<Text>(nameFinder).textAlign, TextAlign.right);
    expect(tester.getRect(nameFinder).left,
        greaterThan(tester.getRect(find.text(trailing)).right));
    expect(glyphX, closeTo(tester.getRect(nameFinder).right, 2));
  });
}
