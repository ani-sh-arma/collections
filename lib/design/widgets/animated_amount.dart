import 'package:flutter/material.dart';

import '../../core/domain/money.dart';
import '../theme/app_theme.dart';
import '../tokens/tokens.dart';

/// Displays a monetary amount or formatted numeric string with tabular figures
/// and per-slot vertical digit rolling when the value changes.
///
/// Honors [AppMotion.isReduced] by switching immediately without slot rolling
/// when animations are disabled.
class AnimatedAmount extends StatefulWidget {
  final Money? money;
  final String? text;
  final String? locale;
  final bool trimZeroDecimals;
  final bool showSign;
  final TextStyle? style;
  final Color? color;
  final TextAlign? textAlign;
  final bool colorBySign;

  const AnimatedAmount({
    super.key,
    required Money this.money,
    this.locale,
    this.trimZeroDecimals = true,
    this.showSign = false,
    this.style,
    this.color,
    this.textAlign,
    this.colorBySign = false,
  }) : text = null;

  const AnimatedAmount.text(
    String this.text, {
    super.key,
    this.style,
    this.color,
    this.textAlign,
    this.colorBySign = false,
  })  : money = null,
        locale = null,
        trimZeroDecimals = true,
        showSign = false;

  @override
  State<AnimatedAmount> createState() => _AnimatedAmountState();
}

class _AnimatedAmountState extends State<AnimatedAmount> {
  /// `1` rolls upward (value increased), `-1` rolls downward (value decreased).
  int _direction = 1;

  String _formatCurrent() {
    final money = widget.money;
    if (money != null) {
      return money.format(
        locale: widget.locale,
        trimZeroDecimals: widget.trimZeroDecimals,
        showSign: widget.showSign,
      );
    }
    return widget.text ?? '';
  }

  int _signOf(AnimatedAmount w) {
    final money = w.money;
    if (money != null) {
      return money.amountMinor.sign;
    }
    final raw = (w.text ?? '').trim();
    if (raw.isEmpty) return 0;
    if (raw.startsWith('-')) return -1;
    final hasNonZeroDigit = RegExp(r'[1-9]').hasMatch(raw);
    return hasNonZeroDigit ? 1 : 0;
  }

  double? _parseApproxValue(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^0-9.\-]'), '');
    return double.tryParse(cleaned);
  }

  @override
  void didUpdateWidget(covariant AnimatedAmount oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldMoney = oldWidget.money;
    final newMoney = widget.money;
    if (oldMoney != null && newMoney != null) {
      if (newMoney.amountMinor > oldMoney.amountMinor) {
        _direction = 1;
      } else if (newMoney.amountMinor < oldMoney.amountMinor) {
        _direction = -1;
      }
      return;
    }

    final oldText = oldWidget.money?.format(
          locale: oldWidget.locale,
          trimZeroDecimals: oldWidget.trimZeroDecimals,
          showSign: oldWidget.showSign,
        ) ??
        oldWidget.text ??
        '';
    final newText = _formatCurrent();
    if (oldText != newText) {
      final oldNum = _parseApproxValue(oldText);
      final newNum = _parseApproxValue(newText);
      if (oldNum != null && newNum != null) {
        if (newNum > oldNum) {
          _direction = 1;
        } else if (newNum < oldNum) {
          _direction = -1;
        }
      } else {
        _direction = 1;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final formatted = _formatCurrent();
    final baseStyle = (widget.style ?? AppTypography.amountBody(palette)).tabular;

    final Color effectiveColor;
    if (widget.color != null) {
      effectiveColor = widget.color!;
    } else if (widget.colorBySign) {
      final sign = _signOf(widget);
      effectiveColor = sign > 0
          ? palette.inflow
          : sign < 0
              ? palette.outflow
              : palette.inkSecondary;
    } else {
      effectiveColor = baseStyle.color ?? palette.inkPrimary;
    }

    final effectiveStyle = baseStyle.copyWith(color: effectiveColor);

    final Widget content;
    if (AppMotion.isReduced(context) || formatted.isEmpty) {
      content = Text(
        formatted,
        style: effectiveStyle,
        textAlign: widget.textAlign,
        maxLines: 1,
        softWrap: false,
      );
    } else {
      final duration = AppMotion.effective(context, AppMotion.standard);
      final direction = _direction;
      final chars = formatted.characters.toList();
      final total = chars.length;

      final mainAxisAlignment = switch (widget.textAlign) {
        TextAlign.right || TextAlign.end => MainAxisAlignment.end,
        TextAlign.center => MainAxisAlignment.center,
        _ => MainAxisAlignment.start,
      };

      content = Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: mainAxisAlignment,
        textDirection: TextDirection.ltr,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          for (var i = 0; i < total; i++)
            _DigitSlot(
              key: ValueKey('slot_${total - 1 - i}'),
              slotId: total - 1 - i,
              char: chars[i],
              style: effectiveStyle,
              duration: duration,
              direction: direction,
            ),
        ],
      );
    }

    return Semantics(
      label: formatted,
      excludeSemantics: true,
      child: content,
    );
  }
}

class _DigitSlot extends StatelessWidget {
  final int slotId;
  final String char;
  final TextStyle style;
  final Duration duration;
  final int direction;

  const _DigitSlot({
    super.key,
    required this.slotId,
    required this.char,
    required this.style,
    required this.duration,
    required this.direction,
  });

  @override
  Widget build(BuildContext context) {
    final currentKey = ValueKey('${slotId}_$char');
    final slideDelta = direction >= 0 ? 0.85 : -0.85;

    return ClipRect(
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.easeOut,
        switchOutCurve: AppMotion.easeOut,
        transitionBuilder: (child, animation) {
          final isIncoming = child.key == currentKey;
          final beginOffset = isIncoming
              ? Offset(0, slideDelta)
              : Offset(0, -slideDelta);

          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: beginOffset,
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: Text(
          char,
          key: currentKey,
          style: style,
          maxLines: 1,
          softWrap: false,
        ),
      ),
    );
  }
}
