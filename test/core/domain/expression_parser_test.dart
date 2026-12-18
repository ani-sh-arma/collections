import 'package:collections/core/domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ExpressionParser.evaluate', () {
    test('parses plain numbers, decimals, and Indian/US commas', () {
      expect(ExpressionParser.evaluate('42'), 42.0);
      expect(ExpressionParser.evaluate('  1,25,000.50  '), 125000.5);
      expect(ExpressionParser.evaluate('1,000,000'), 1000000.0);
      expect(ExpressionParser.evaluate('.5'), 0.5);
    });

    test('respects operator precedence and parentheses', () {
      expect(ExpressionParser.evaluate('2 + 3 * 4'), 14.0);
      expect(ExpressionParser.evaluate('(2 + 3) * 4'), 20.0);
      expect(ExpressionParser.evaluate('10 - 3 - 2'), 5.0);
      expect(ExpressionParser.evaluate('24 / 3 / 2'), 4.0);
      expect(ExpressionParser.evaluate('((10 + 5) * 2) / 3'), 10.0);
    });

    test('supports unicode multiplication/division and unary signs', () {
      expect(ExpressionParser.evaluate('12 × 5 ÷ 3'), 20.0);
      expect(ExpressionParser.evaluate('-50 + 120'), 70.0);
      expect(ExpressionParser.evaluate('-(10 + 20)'), -30.0);
      expect(ExpressionParser.evaluate('2 * -3'), -6.0);
      expect(ExpressionParser.evaluate('+15 + +5'), 20.0);
    });

    test('returns null for invalid syntax, empty input, and div-by-zero', () {
      expect(ExpressionParser.evaluate(''), isNull);
      expect(ExpressionParser.evaluate('   '), isNull);
      expect(ExpressionParser.evaluate(','), isNull);
      expect(ExpressionParser.evaluate('10 / 0'), isNull);
      expect(ExpressionParser.evaluate('10 ÷ (5 - 5)'), isNull);
      expect(ExpressionParser.evaluate('(1 + 2'), isNull);
      expect(ExpressionParser.evaluate('1 + 2)'), isNull);
      expect(ExpressionParser.evaluate('()'), isNull);
      expect(ExpressionParser.evaluate('1 + * 2'), isNull);
      expect(ExpressionParser.evaluate('1.2.3'), isNull);
      expect(ExpressionParser.evaluate('.'), isNull);
      expect(ExpressionParser.evaluate('12abc'), isNull);
      expect(ExpressionParser.evaluate('2(3)'), isNull);
    });
  });

  group('ExpressionParser.evaluateToMinor', () {
    test('rounds evaluated expressions to minor units', () {
      expect(ExpressionParser.evaluateToMinor('100 / 3'), 3333);
      expect(ExpressionParser.evaluateToMinor('200 / 3'), 6667);
      expect(
        ExpressionParser.evaluateToMinor('1,250.5 + 249.5', decimalDigits: 2),
        150000,
      );
      expect(
        ExpressionParser.evaluateToMinor('100 / 3', decimalDigits: 0),
        33,
      );
      expect(ExpressionParser.evaluateToMinor('10 / 0'), isNull);
      expect(
        () => ExpressionParser.evaluateToMinor('10', decimalDigits: -1),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('ExpressionParser.isExpression', () {
    test('distinguishes plain/negative numbers from arithmetic expressions', () {
      expect(ExpressionParser.isExpression(''), isFalse);
      expect(ExpressionParser.isExpression('100'), isFalse);
      expect(ExpressionParser.isExpression('1,25,000.50'), isFalse);
      expect(ExpressionParser.isExpression('-100'), isFalse);
      expect(ExpressionParser.isExpression('  -1,250.25  '), isFalse);
      expect(ExpressionParser.isExpression('-'), isFalse);

      expect(ExpressionParser.isExpression('100 + 200'), isTrue);
      expect(ExpressionParser.isExpression('-100 + 50'), isTrue);
      expect(ExpressionParser.isExpression('500 - 100'), isTrue);
      expect(ExpressionParser.isExpression('50 × 2'), isTrue);
      expect(ExpressionParser.isExpression('100 ÷ 4'), isTrue);
      expect(ExpressionParser.isExpression('100 * 1.18'), isTrue);
      expect(ExpressionParser.isExpression('100 / 2'), isTrue);
    });
  });
}
