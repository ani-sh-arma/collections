import 'exceptions.dart';

/// Safe recursive-descent arithmetic expression parser for amount inputs.
class ExpressionParser {
  const ExpressionParser._();

  static const Set<String> _operators = {'+', '-', '*', '/', '×', '÷'};
  static const int _maxDecimalDigits = 12;
  static const int _maxRecursionDepth = 64;
  static const double _maxSafeMinorDouble = 9007199254740991.0;
  static final BigInt _maxSafeMinorBigInt = BigInt.from(9007199254740991);

  /// Evaluates an arithmetic [input] string, returning `null` if [input] is
  /// empty, syntactically invalid, exceeds nesting limits, divides by zero, or
  /// produces a non-finite value.
  static double? evaluate(String input) {
    final normalized = input.trim();
    if (normalized.isEmpty) {
      return null;
    }

    final tokens = _tokenize(normalized);
    if (tokens == null || tokens.isEmpty) {
      return null;
    }

    final parser = _Parser(tokens, maxDepth: _maxRecursionDepth);
    final result = parser.parse();
    if (result == null || !result.isFinite) {
      return null;
    }
    return result;
  }

  /// Evaluates [input] and rounds the result to integer minor units using
  /// `10^decimalDigits`.
  ///
  /// Uses exact decimal arithmetic for plain numeric inputs to avoid IEEE-754
  /// drift (e.g. `'1.005'` -> `101` rather than `100`).
  static int? evaluateToMinor(String input, {int decimalDigits = 2}) {
    if (decimalDigits < 0 || decimalDigits > _maxDecimalDigits) {
      throw const DomainValidationException(
        'decimalDigits must be between 0 and 12.',
      );
    }

    final plainMinor = _tryParsePlainDecimalToMinor(input, decimalDigits);
    if (plainMinor.matched) {
      return plainMinor.value;
    }

    final value = evaluate(input);
    if (value == null) {
      return null;
    }
    final scaled = value * _pow10(decimalDigits);
    if (!scaled.isFinite || scaled.abs() > _maxSafeMinorDouble) {
      return null;
    }
    return scaled.round();
  }

  /// Returns `true` if [input] contains an arithmetic operator beyond a single
  /// plain number or leading sign (`+` or `-`).
  static bool isExpression(String input) {
    var cleaned = input.replaceAll(',', '').trim();
    if (cleaned.isEmpty) {
      return false;
    }
    if (cleaned.startsWith('-') || cleaned.startsWith('+')) {
      cleaned = cleaned.substring(1).trimLeft();
      if (cleaned.isEmpty) {
        return false;
      }
    }
    for (var i = 0; i < cleaned.length; i++) {
      if (_operators.contains(cleaned[i])) {
        return true;
      }
    }
    return false;
  }

  /// Attempts exact BigInt rounding for a single signed decimal literal
  /// (supporting valid international and Indian comma groupings).
  static ({bool matched, int? value}) _tryParsePlainDecimalToMinor(
    String input,
    int decimalDigits,
  ) {
    var s = input.trim();
    if (s.isEmpty) {
      return (matched: false, value: null);
    }

    var negative = false;
    if (s.startsWith('-')) {
      negative = true;
      s = s.substring(1).trimLeft();
    } else if (s.startsWith('+')) {
      s = s.substring(1).trimLeft();
    }
    if (s.isEmpty) {
      return (matched: false, value: null);
    }

    final dotIndex = s.indexOf('.');
    if (dotIndex != -1 && s.indexOf('.', dotIndex + 1) != -1) {
      return (matched: false, value: null);
    }

    final intPartRaw = dotIndex == -1 ? s : s.substring(0, dotIndex);
    final fracPart = dotIndex == -1 ? '' : s.substring(dotIndex + 1);

    // Must contain only digits/commas in integer part and digits in fractional part.
    for (var i = 0; i < intPartRaw.length; i++) {
      final ch = intPartRaw[i];
      if (!_isDigit(ch) && ch != ',') {
        return (matched: false, value: null);
      }
    }
    for (var i = 0; i < fracPart.length; i++) {
      if (!_isDigit(fracPart[i])) {
        return (matched: false, value: null);
      }
    }

    final hasIntDigits = intPartRaw.replaceAll(',', '').isNotEmpty;
    if (!hasIntDigits && fracPart.isEmpty) {
      return (matched: false, value: null);
    }
    if (intPartRaw.contains(',') && !_isValidCommaGrouping(intPartRaw)) {
      return (matched: true, value: null);
    }

    final intDigits = intPartRaw.replaceAll(',', '');
    final normalizedInt = intDigits.isEmpty ? '0' : intDigits;

    BigInt scaled;
    if (fracPart.length <= decimalDigits) {
      final paddedFrac = fracPart.padRight(decimalDigits, '0');
      scaled = BigInt.parse('$normalizedInt$paddedFrac');
    } else {
      final keptFrac = fracPart.substring(0, decimalDigits);
      final nextDigit = fracPart.codeUnitAt(decimalDigits) - 48;
      scaled = BigInt.parse('$normalizedInt$keptFrac');
      if (nextDigit >= 5) {
        scaled += BigInt.one;
      }
    }

    if (scaled > _maxSafeMinorBigInt) {
      return (matched: true, value: null);
    }
    final signed = negative ? -scaled : scaled;
    return (matched: true, value: signed.toInt());
  }

  static bool _isValidCommaGrouping(String intPart) {
    final groups = intPart.split(',');
    if (groups.length < 2) return true;
    for (final g in groups) {
      if (g.isEmpty) return false;
    }
    final firstLen = groups.first.length;
    if (firstLen < 1 || firstLen > 3) return false;

    final isInternational = groups.skip(1).every((g) => g.length == 3);
    if (isInternational) return true;

    final lastIsThree = groups.last.length == 3;
    final middleAreTwo = groups
        .sublist(1, groups.length - 1)
        .every((g) => g.length == 2);
    return firstLen <= 2 && lastIsThree && middleAreTwo;
  }

  static List<_Token>? _tokenize(String input) {
    final tokens = <_Token>[];
    var i = 0;

    while (i < input.length) {
      final ch = input[i];
      if (_isWhitespace(ch)) {
        i++;
        continue;
      }

      if (ch == '(') {
        tokens.add(const _Token(_TokenType.leftParen));
        i++;
        continue;
      }
      if (ch == ')') {
        tokens.add(const _Token(_TokenType.rightParen));
        i++;
        continue;
      }
      if (ch == '+') {
        tokens.add(const _Token(_TokenType.plus));
        i++;
        continue;
      }
      if (ch == '-') {
        tokens.add(const _Token(_TokenType.minus));
        i++;
        continue;
      }
      if (ch == '*' || ch == '×') {
        tokens.add(const _Token(_TokenType.multiply));
        i++;
        continue;
      }
      if (ch == '/' || ch == '÷') {
        tokens.add(const _Token(_TokenType.divide));
        i++;
        continue;
      }

      if (_isDigit(ch) || ch == '.') {
        final start = i;
        var hasDigit = false;
        var hasDot = false;
        var hasComma = false;
        var dotIndex = -1;

        while (i < input.length) {
          final c = input[i];
          if (_isDigit(c)) {
            hasDigit = true;
            i++;
          } else if (c == ',') {
            if (hasDot) {
              return null;
            }
            hasComma = true;
            i++;
          } else if (c == '.') {
            if (hasDot) {
              return null;
            }
            hasDot = true;
            dotIndex = i - start;
            i++;
          } else {
            break;
          }
        }

        if (!hasDigit) {
          return null;
        }
        final rawToken = input.substring(start, i);
        if (hasComma) {
          final intPart = dotIndex == -1
              ? rawToken
              : rawToken.substring(0, dotIndex);
          if (!_isValidCommaGrouping(intPart)) {
            return null;
          }
        }
        final value = double.tryParse(rawToken.replaceAll(',', ''));
        if (value == null) {
          return null;
        }
        tokens.add(_Token(_TokenType.number, value));
        continue;
      }

      return null;
    }

    return tokens;
  }

  static bool _isWhitespace(String ch) =>
      ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';

  static bool _isDigit(String ch) {
    final code = ch.codeUnitAt(0);
    return code >= 48 && code <= 57;
  }

  static int _pow10(int exponent) {
    if (exponent < 0 || exponent > _maxDecimalDigits) {
      throw const DomainValidationException(
        'decimalDigits must be between 0 and 12.',
      );
    }
    var result = 1;
    for (var i = 0; i < exponent; i++) {
      result *= 10;
    }
    return result;
  }
}

enum _TokenType {
  number,
  plus,
  minus,
  multiply,
  divide,
  leftParen,
  rightParen,
}

class _Token {
  final _TokenType type;
  final double? number;

  const _Token(this.type, [this.number]);
}

class _Parser {
  final List<_Token> _tokens;
  final int _maxDepth;
  int _pos = 0;
  int _depth = 0;
  bool _failed = false;

  _Parser(this._tokens, {required int maxDepth}) : _maxDepth = maxDepth;

  double? parse() {
    final value = _parseExpr();
    if (_failed || _pos != _tokens.length) {
      return null;
    }
    return value;
  }

  double _parseExpr() {
    var value = _parseTerm();
    while (!_failed && _pos < _tokens.length) {
      final type = _tokens[_pos].type;
      if (type == _TokenType.plus) {
        _pos++;
        value += _parseTerm();
      } else if (type == _TokenType.minus) {
        _pos++;
        value -= _parseTerm();
      } else {
        break;
      }
    }
    return value;
  }

  double _parseTerm() {
    var value = _parseFactor();
    while (!_failed && _pos < _tokens.length) {
      final type = _tokens[_pos].type;
      if (type == _TokenType.multiply) {
        _pos++;
        value *= _parseFactor();
      } else if (type == _TokenType.divide) {
        _pos++;
        final divisor = _parseFactor();
        if (divisor == 0) {
          _failed = true;
          return 0;
        }
        value /= divisor;
      } else {
        break;
      }
    }
    return value;
  }

  double _parseFactor() {
    var sign = 1.0;
    while (_pos < _tokens.length) {
      final type = _tokens[_pos].type;
      if (type == _TokenType.plus) {
        _pos++;
      } else if (type == _TokenType.minus) {
        _pos++;
        sign = -sign;
      } else {
        break;
      }
    }
    if (_pos >= _tokens.length) {
      _failed = true;
      return 0;
    }
    final value = _parsePrimary();
    return sign < 0 ? -value : value;
  }

  double _parsePrimary() {
    if (_pos >= _tokens.length) {
      _failed = true;
      return 0;
    }

    final token = _tokens[_pos];
    if (token.type == _TokenType.number) {
      _pos++;
      return token.number!;
    }
    if (token.type == _TokenType.leftParen) {
      if (_depth >= _maxDepth) {
        _failed = true;
        return 0;
      }
      _depth++;
      _pos++;
      final value = _parseExpr();
      _depth--;
      if (_failed ||
          _pos >= _tokens.length ||
          _tokens[_pos].type != _TokenType.rightParen) {
        _failed = true;
        return 0;
      }
      _pos++;
      return value;
    }

    _failed = true;
    return 0;
  }
}
