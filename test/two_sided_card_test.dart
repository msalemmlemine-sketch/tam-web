import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/member_identity_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('two ID-1 faces, front card fields and rear QR', () async {
    const card = MemberIdentityCard(
      name: 'محمد الأمين محمود الحسن',
      institution: 'ثانوية نموذجية',
      district: 'ألاك',
      number: 'APM05-02-0007',
    );
    final review = await card.toPdf(preview: true);
    expect(
      RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(review)),
      hasLength(2),
    );
    final actual = await card.toPdf(
      printedQr: 'TAMCARD2:20261215abcdef01987654abcdef0123',
    );
    expect(
      RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(actual)),
      hasLength(2),
    );
    final camera = await card.toPdf(
      printedQr: 'https://msalemmlemine-sketch.github.io/tam-web/card/#20261215abcdef01987654abcdef0123',
    );
    expect(
      RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(camera)),
      hasLength(2),
    );
    final proof = Platform.environment['TAM_CARD_QR_PROOF'];
    if (proof != null) {
      await Directory(proof).create(recursive: true);
      await File('$proof/camera.pdf').writeAsBytes(camera);
      await File('$proof/internal.pdf').writeAsBytes(actual);
      await File('$proof/preview.pdf').writeAsBytes(review);
    }
    if (Platform.environment['TAM_CARD_REVIEW'] == '1') {
      await File('two-sided/TAM-Card-Proof.pdf').writeAsBytes(review);
      await File('two-sided/test-code.pdf').writeAsBytes(actual);
    }
  });
}
