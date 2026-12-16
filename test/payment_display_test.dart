import 'package:flutter_test/flutter_test.dart';

import 'package:stayserve/core/utils/validators.dart';
import 'package:stayserve/features/payments/presentation/widgets/platform_fee_sheet.dart';

void main() {
  group('the amount of a payment is written with exactly one rupee sign', () {
    test('the instruction below the UPI buttons carries one symbol', () {
      final text = buildPaymentInstruction(
        amount: 500,
        payeeVpa: 'stay@upi',
        canOpenUpiApp: true,
      );

      expect(text, isNot(contains('₹₹')));
      expect('₹'.allMatches(text).length, 1);
      expect(text, contains('₹500.00'));
      expect(text, contains('stay@upi'));
      expect(text, contains('in your own UPI app'));
    });

    test(
      'the instruction names the bank app when no UPI app can be opened',
      () {
        final text = buildPaymentInstruction(
          amount: 133.5,
          payeeVpa: 'stay@upi',
          canOpenUpiApp: false,
        );

        expect(text, isNot(contains('₹₹')));
        expect('₹'.allMatches(text).length, 1);
        expect(text, contains('from your bank app'));
      },
    );

    test('the formatter itself already carries the symbol', () {
      // The bug was a second symbol in front of the formatted amount.
      final formatted = AppFormatters.formatCurrencyWithDecimals(500);
      expect(formatted, startsWith('₹'));
      expect('₹'.allMatches(formatted).length, 1);
    });

    test('the amount of the sheet is written without a second symbol', () {
      // Every amount of the app goes through the same formatter, so the
      // helper must not add a symbol of its own either.
      final text = buildPaymentInstruction(
        amount: 0,
        payeeVpa: 'stay@upi',
        canOpenUpiApp: true,
      );
      expect(text, isNot(contains('₹₹')));
    });
  });
}
