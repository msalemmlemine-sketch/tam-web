import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/receipt_payment_details.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('missing or malformed destinations are never displayed', () {
    for (final x in ['', 'unknown', '100', 'https://example.org']) {
      expect(ReceiptPaymentDetails.approvedNumber(x), isNull);
    }
    expect(
      ReceiptPaymentDetails.approvedNumber(' +222 22-00-00-00 '),
      '+22222000000',
    );
  });
  test('all three official icons are bundled as PNG assets', () async {
    for (final key in ['bankily', 'masrifi', 'sedad']) {
      final image = await rootBundle.load('assets/payment/$key.png');
      expect(image.getUint32(0), 0x89504e47);
    }
  });
}
