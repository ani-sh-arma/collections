import 'package:equatable/equatable.dart';
import 'package:intl/intl.dart';

import 'exceptions.dart';

/// Metadata describing display and precision rules for an ISO currency code.
class CurrencyInfo extends Equatable {
  final String code;
  final String symbol;
  final int decimalDigits;
  final String defaultLocale;

  const CurrencyInfo({
    required this.code,
    required this.symbol,
    required this.decimalDigits,
    required this.defaultLocale,
  });

  static const CurrencyInfo inr = CurrencyInfo(
    code: 'INR',
    symbol: '₹',
    decimalDigits: 2,
    defaultLocale: 'en_IN',
  );

  static const CurrencyInfo usd = CurrencyInfo(
    code: 'USD',
    symbol: r'$',
    decimalDigits: 2,
    defaultLocale: 'en_US',
  );

  static const CurrencyInfo eur = CurrencyInfo(
    code: 'EUR',
    symbol: '€',
    decimalDigits: 2,
    defaultLocale: 'de_DE',
  );

  static const CurrencyInfo gbp = CurrencyInfo(
    code: 'GBP',
    symbol: '£',
    decimalDigits: 2,
    defaultLocale: 'en_GB',
  );

  static const CurrencyInfo jpy = CurrencyInfo(
    code: 'JPY',
    symbol: '¥',
    decimalDigits: 0,
    defaultLocale: 'ja_JP',
  );

  static const CurrencyInfo aed = CurrencyInfo(
    code: 'AED',
    symbol: 'AED ',
    decimalDigits: 2,
    defaultLocale: 'en_AE',
  );

  static const CurrencyInfo sgd = CurrencyInfo(
    code: 'SGD',
    symbol: r'S$',
    decimalDigits: 2,
    defaultLocale: 'en_SG',
  );

  static const CurrencyInfo aud = CurrencyInfo(
    code: 'AUD',
    symbol: r'A$',
    decimalDigits: 2,
    defaultLocale: 'en_AU',
  );

  static const CurrencyInfo cad = CurrencyInfo(
    code: 'CAD',
    symbol: r'CA$',
    decimalDigits: 2,
    defaultLocale: 'en_CA',
  );

  /// Resolves [CurrencyInfo] for a given currency [code], falling back to a
  /// generic 2-decimal descriptor if unknown.
  factory CurrencyInfo.of(String code) {
    final upper = code.trim().toUpperCase();
    if (upper.isEmpty) {
      return inr;
    }
    switch (upper) {
      case 'INR':
        return inr;
      case 'USD':
        return usd;
      case 'EUR':
        return eur;
      case 'GBP':
        return gbp;
      case 'JPY':
        return jpy;
      case 'AED':
        return aed;
      case 'SGD':
        return sgd;
      case 'AUD':
        return aud;
      case 'CAD':
        return cad;
      default:
        return CurrencyInfo(
          code: upper,
          symbol: '$upper ',
          decimalDigits: 2,
          defaultLocale: 'en_US',
        );
    }
  }

  @override
  List<Object?> get props => [code, symbol, decimalDigits, defaultLocale];
}

/// Immutable monetary value stored in integer minor units (e.g. paise, cents).
class Money extends Equatable implements Comparable<Money> {
  static const int _intMin = -9223372036854775808;
  static const double _maxSafeMinorDouble = 9007199254740991.0;
  static final BigInt _minInt64 = BigInt.parse('-9223372036854775808');
  static final BigInt _maxInt64 = BigInt.parse('9223372036854775807');

  final int amountMinor;
  final String currencyCode;

  const Money(this.amountMinor, [this.currencyCode = 'INR']);

  const Money.zero([this.currencyCode = 'INR']) : amountMinor = 0;

  /// Creates [Money] from a major-unit value, rounding to the nearest minor
  /// unit using `10^decimalDigits`.
  factory Money.fromMajor(num amount, [String currencyCode = 'INR']) {
    final normalizedCode = _normalizeCurrencyCode(currencyCode);
    final info = CurrencyInfo.of(normalizedCode);
    final scale = _pow10(info.decimalDigits);

    if (amount is int) {
      final scaledBig = BigInt.from(amount) * BigInt.from(scale);
      if (scaledBig < _minInt64 || scaledBig > _maxInt64) {
        throw const DomainValidationException(
          'Amount overflows 64-bit minor unit range.',
        );
      }
      return Money(scaledBig.toInt(), info.code);
    }

    if (!amount.isFinite) {
      throw const DomainValidationException('Amount must be finite.');
    }
    final scaled = amount * scale;
    if (!scaled.isFinite || scaled.abs() > _maxSafeMinorDouble) {
      throw const DomainValidationException(
        'Amount overflows safe minor unit range.',
      );
    }
    return Money(scaled.round(), info.code);
  }

  /// Deserializes [Money] from a JSON map.
  factory Money.fromJson(Map<String, Object?> json) {
    final amountRaw = json['amountMinor'];
    if (amountRaw is! int) {
      throw const DomainValidationException(
        'Invalid or missing amountMinor in Money JSON.',
      );
    }
    final currencyRaw = json['currencyCode'];
    if (currencyRaw != null && currencyRaw is! String) {
      throw const DomainValidationException(
        'Invalid currencyCode in Money JSON.',
      );
    }
    return Money(amountRaw, _normalizeCurrencyCode(currencyRaw as String?));
  }

  CurrencyInfo get currency => CurrencyInfo.of(currencyCode);

  bool get isZero => amountMinor == 0;
  bool get isPositive => amountMinor > 0;
  bool get isNegative => amountMinor < 0;

  Money get abs {
    if (amountMinor == _intMin) {
      throw const DomainValidationException(
        'Cannot negate minimum 64-bit integer value.',
      );
    }
    return amountMinor < 0 ? Money(-amountMinor, currencyCode) : this;
  }

  Money operator -() {
    if (amountMinor == _intMin) {
      throw const DomainValidationException(
        'Cannot negate minimum 64-bit integer value.',
      );
    }
    return Money(-amountMinor, currencyCode);
  }

  Money operator +(Money other) {
    _assertSameCurrency(other);
    return Money(amountMinor + other.amountMinor, currencyCode);
  }

  Money operator -(Money other) {
    _assertSameCurrency(other);
    return Money(amountMinor - other.amountMinor, currencyCode);
  }

  bool operator <(Money other) {
    _assertSameCurrency(other);
    return amountMinor < other.amountMinor;
  }

  bool operator <=(Money other) {
    _assertSameCurrency(other);
    return amountMinor <= other.amountMinor;
  }

  bool operator >(Money other) {
    _assertSameCurrency(other);
    return amountMinor > other.amountMinor;
  }

  bool operator >=(Money other) {
    _assertSameCurrency(other);
    return amountMinor >= other.amountMinor;
  }

  @override
  int compareTo(Money other) {
    _assertSameCurrency(other);
    return amountMinor.compareTo(other.amountMinor);
  }

  /// Formats this monetary amount using [NumberFormat.currency].
  ///
  /// Negative values place `-` before the formatted currency string (e.g.
  /// `-₹1,25,000`). When [trimZeroDecimals] is `true`, whole-unit amounts omit
  /// trailing fractional zeros.
  String format({
    String? locale,
    bool trimZeroDecimals = true,
    bool showSign = false,
  }) {
    final info = CurrencyInfo.of(currencyCode);
    final requestedLocale = locale ?? info.defaultLocale;
    final effectiveLocale =
        Intl.verifiedLocale(
          requestedLocale,
          NumberFormat.localeExists,
          onFailure: (_) =>
              Intl.verifiedLocale(
                info.defaultLocale,
                NumberFormat.localeExists,
                onFailure: (_) => 'en_US',
              ) ??
              'en_US',
        ) ??
        'en_US';
    final scale = _pow10(info.decimalDigits);
    final absMinorBig = BigInt.from(amountMinor).abs();
    final scaleBig = BigInt.from(scale);
    final hasFraction =
        info.decimalDigits > 0 && (absMinorBig % scaleBig != BigInt.zero);
    final effectiveDigits = (hasFraction || !trimZeroDecimals)
        ? info.decimalDigits
        : 0;

    final num majorValue = info.decimalDigits == 0
        ? absMinorBig.toDouble()
        : (absMinorBig / scaleBig);
    final formatter = NumberFormat.currency(
      locale: effectiveLocale,
      symbol: info.symbol,
      decimalDigits: effectiveDigits,
    );
    final formattedAbs = formatter.format(majorValue);

    if (amountMinor < 0) {
      return '-$formattedAbs';
    }
    if (amountMinor > 0 && showSign) {
      return '+$formattedAbs';
    }
    return formattedAbs;
  }

  Map<String, Object?> toJson() => {
    'amountMinor': amountMinor,
    'currencyCode': currencyCode,
  };

  void _assertSameCurrency(Money other) {
    if (_normalizeCurrencyCode(currencyCode) !=
        _normalizeCurrencyCode(other.currencyCode)) {
      throw DomainValidationException(
        'Currency mismatch: cannot combine $currencyCode with ${other.currencyCode}.',
      );
    }
  }

  static String _normalizeCurrencyCode(String? code) {
    final trimmed = code?.trim().toUpperCase() ?? '';
    return trimmed.isEmpty ? 'INR' : trimmed;
  }

  static int _pow10(int exponent) {
    var result = 1;
    for (var i = 0; i < exponent; i++) {
      result *= 10;
    }
    return result;
  }

  @override
  List<Object?> get props => [
    amountMinor,
    _normalizeCurrencyCode(currencyCode),
  ];
}
