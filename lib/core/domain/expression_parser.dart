import 'exceptions.dart';

/// Safe recursive-descent arithmetic expression parser for amount inputs.
class ExpressionParser {
  const ExpressionParser._();

  static const Set<String> _operators = {'+', '-', '*', '/', '×', '÷'};

  /// Evaluates an arithmetic [input] string, returning `null` if [input] is
  /// empty, syntactically invalid, divides by zero, or produces a non-finite
  /// value.
  static double? evaluate(String input) {
    final normalized = input.replaceAll(',', '').trim();
    if (normalized.isEmpty) {
      return null;
    }

    final tokens = _tokenize(normalized);
    if (tokens == null || tokens.isEmpty) {
      return null;
    }

    final parser = _Parser(tokens);
    final result = parser.parse();
    if (result == null || !result.isFinite) {
      return null;
    }
    return result;
  }

  /// Evaluates [input] and rounds the result to integer minor units using
  /// `10^decimalDigits`.
  static int? evaluateToMinor(String input, {int decimalDigits = 2}) {
    if (decimalDigits < 0) {
      throw const DomainValidationException(
        'decimalDigits must be non-negative.',
      );
    }
    final value = evaluate(input);
    if (value == null) {
      return null;
    }
    final scaled = value * _pow10(decimalDigits);
    if (!scaled.isFinite) {
      return null;
    }
    return scaled.round();
  }

  /// Returns `true` if [input] contains an arithmetic operator beyond a single
  /// plain number or leading negative sign.
  static bool isExpression(String input) {
    var cleaned = input.replaceAll(',', '').trim();
    if (cleaned.isEmpty) {
      return false;
    }
    if (cleaned.startsWith('-')) {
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

        while (i < input.length) {
          final c = input[i];
          if (_isDigit(c)) {
            hasDigit = true;
            i++;
          } else if (c == '.') {
            if (hasDot) {
              return null;
            }
            hasDot = true;
            i++;
          } else {
            break;
          }
        }

        if (!hasDigit) {
          return null;
        }
        final value = double.tryParse(input.substring(start, i));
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
  int _pos = 0;
  bool _failed = false;

  _Parser(this._tokens);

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
    if (_pos >= _tokens.length) {
      _failed = true;
      return 0;
    }

    final type = _tokens[_pos].type;
    if (type == _TokenType.plus) {
      _pos++;
      return _parseFactor();
    }
    if (type == _TokenType.minus) {
      _pos++;
      return -_parseFactor();
    }
    return _parsePrimary();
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
      _pos++;
      final value = _parseExpr();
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
