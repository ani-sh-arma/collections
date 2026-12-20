import 'package:collections/core/domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CurrencyInfo', () {
    test('resolves known currencies case-insensitively', () {
      expect(CurrencyInfo.of('inr'), CurrencyInfo.inr);
      expect(CurrencyInfo.of(' USD ').symbol, r'$');
      expect(CurrencyInfo.of('EUR').defaultLocale, 'de_DE');
      expect(CurrencyInfo.of('GBP').symbol, '£');
      expect(CurrencyInfo.of('JPY').decimalDigits, 0);
      expect(CurrencyInfo.of('JPY').symbol, '¥');
      expect(CurrencyInfo.of('AED').symbol, 'AED ');
      expect(CurrencyInfo.of('SGD').symbol, r'S$');
      expect(CurrencyInfo.of('AUD').symbol, r'A$');
      expect(CurrencyInfo.of('CAD').symbol, r'CA$');
    });

    test('falls back cleanly for unknown currency codes', () {
      final chf = CurrencyInfo.of('chf');
      expect(chf.code, 'CHF');
      expect(chf.symbol, 'CHF ');
      expect(chf.decimalDigits, 2);
      expect(chf.defaultLocale, 'en_US');
    });
  });

  group('Money', () {
    test('constructors and predicates behave accurately', () {
      const zero = Money.zero();
      expect(zero.amountMinor, 0);
      expect(zero.currencyCode, 'INR');
      expect(zero.isZero, isTrue);
      expect(zero.isPositive, isFalse);
      expect(zero.isNegative, isFalse);

      final positive = Money.fromMajor(125.50);
      expect(positive.amountMinor, 12550);
      expect(positive.isPositive, isTrue);
      expect(positive.isNegative, isFalse);

      final negative = -positive;
      expect(negative.amountMinor, -12550);
      expect(negative.isNegative, isTrue);
      expect(negative.abs, positive);

      final jpy = Money.fromMajor(500.6, 'jpy');
      expect(jpy.amountMinor, 501);
      expect(jpy.currencyCode, 'JPY');

      expect(
        () => Money.fromMajor(double.nan),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => Money.fromMajor(double.infinity),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('arithmetic and comparison operators work and reject mismatches', () {
      const a = Money(1000, 'INR');
      const b = Money(250, 'INR');
      const usd = Money(1000, 'USD');

      expect(a + b, const Money(1250, 'INR'));
      expect(a - b, const Money(750, 'INR'));
      expect(b < a, isTrue);
      expect(b <= a, isTrue);
      expect(a <= a, isTrue);
      expect(a > b, isTrue);
      expect(a >= b, isTrue);
      expect(a >= a, isTrue);
      expect(a.compareTo(b), greaterThan(0));

      expect(() => a + usd, throwsA(isA<DomainValidationException>()));
      expect(() => a - usd, throwsA(isA<DomainValidationException>()));
      expect(() => a < usd, throwsA(isA<DomainValidationException>()));
      expect(() => a <= usd, throwsA(isA<DomainValidationException>()));
      expect(() => a > usd, throwsA(isA<DomainValidationException>()));
      expect(() => a >= usd, throwsA(isA<DomainValidationException>()));
    });

    test('formats en_IN lakhs/crores, negative, zero, and showSign cleanly', () {
      expect(Money.fromMajor(125000, 'INR').format(), '₹1,25,000');
      expect(Money.fromMajor(10000000, 'INR').format(), '₹1,00,00,000');
      expect(Money.fromMajor(-125000, 'INR').format(), '-₹1,25,000');
      expect(
        Money.fromMajor(500, 'INR').format(showSign: true),
        '+₹500',
      );
      expect(const Money.zero('INR').format(showSign: true), '₹0');
      expect(
        Money.fromMajor(500, 'INR').format(trimZeroDecimals: false),
        '₹500.00',
      );
      expect(Money.fromMajor(125.5, 'INR').format(), '₹125.50');
    });

    test('formats USD, GBP, JPY, EUR, and fallback currencies', () {
      expect(Money.fromMajor(1250.5, 'USD').format(), r'$1,250.50');
      expect(Money.fromMajor(-50, 'USD').format(), r'-$50');
      expect(Money.fromMajor(1250, 'GBP').format(), '£1,250');
      expect(Money.fromMajor(1250, 'JPY').format(), '¥1,250');
      expect(Money.fromMajor(1250, 'AUD').format(), r'A$1,250');
      expect(Money.fromMajor(1250, 'CHF').format(), 'CHF 1,250');

      final eur = Money.fromMajor(-1250.5, 'EUR').format();
      expect(eur.startsWith('-'), isTrue);
      expect(eur, contains('€'));
      expect(eur, contains('1.250,50'));
    });

    test('serializes to and from JSON', () {
      const original = Money(45075, 'USD');
      final json = original.toJson();
      expect(json, {'amountMinor': 45075, 'currencyCode': 'USD'});
      expect(Money.fromJson(json), original);

      expect(
        () => Money.fromJson({'currencyCode': 'INR'}),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => Money.fromJson({'amountMinor': 100, 'currencyCode': 123}),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        Money.fromJson({'amountMinor': 100, 'currencyCode': '  usd  '}),
        const Money(100, 'USD'),
      );
      expect(
        Money.fromJson({'amountMinor': 100, 'currencyCode': '   '}),
        const Money(100, 'INR'),
      );
    });

    test('guards overflow, unknown locales, int.min, and currency trimming', () {
      // Overflow guards in Money.fromMajor.
      expect(
        () => Money.fromMajor(9223372036854775807, 'INR'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => Money.fromMajor(1e307, 'INR'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => Money.fromMajor(1e20, 'INR'),
        throwsA(isA<DomainValidationException>()),
      );

      // Unknown locale falls back cleanly instead of throwing ArgumentError.
      expect(
        Money.fromMajor(1250, 'INR').format(locale: 'zz_ZZ'),
        '₹1,250',
      );

      // int.min cannot be negated and formats with a single leading '-'.
      const minMoney = Money(-9223372036854775808, 'INR');
      expect(() => minMoney.abs, throwsA(isA<DomainValidationException>()));
      expect(() => -minMoney, throwsA(isA<DomainValidationException>()));
      final formattedMin = minMoney.format();
      expect(formattedMin.startsWith('-'), isTrue);
      expect(formattedMin.startsWith('--'), isFalse);

      // Currency code trimming & uppercase normalization.
      expect(const Money(100, ' inr '), const Money(100, 'INR'));
      expect(
        const Money(100, ' inr ') + const Money(50, 'INR'),
        const Money(150, ' inr '),
      );

      // Blank currency code resolves to INR so format matches Money ==.
      expect(CurrencyInfo.of(''), CurrencyInfo.inr);
      expect(CurrencyInfo.of('   '), CurrencyInfo.inr);
      expect(const Money(100, '').format(), const Money(100, 'INR').format());
    });
  });
}
