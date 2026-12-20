import 'package:flutter/material.dart';

import '../tokens/tokens.dart';

/// Restrained press-scale wrapper for interactive cards, chips, and rows.
///
/// Scales gently to [pressedScale] on pointer down using [AppMotion.fast] and
/// honors reduced-motion preferences.
class TactilePressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final BorderRadius? borderRadius;
  final bool haptic;
  final HitTestBehavior behavior;

  const TactilePressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.borderRadius,
    this.haptic = false,
    this.behavior = HitTestBehavior.opaque,
  });

  @override
  State<TactilePressable> createState() => _TactilePressableState();
}

class _TactilePressableState extends State<TactilePressable> {
  bool _pressed = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  void _handleTap() {
    if (widget.haptic) {
      AppHaptics.selection();
    }
    widget.onTap?.call();
  }

  void _handleLongPress() {
    if (widget.haptic) {
      AppHaptics.selection();
    }
    widget.onLongPress?.call();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.borderRadius != null
        ? ClipRRect(borderRadius: widget.borderRadius!, child: widget.child)
        : widget.child;

    return Semantics(
      button: true,
      enabled: _enabled,
      child: GestureDetector(
        behavior: widget.behavior,
        onTapDown: _enabled ? (_) => _setPressed(true) : null,
        onTapUp: _enabled ? (_) => _setPressed(false) : null,
        onTapCancel: _enabled ? () => _setPressed(false) : null,
        onTap: widget.onTap != null ? _handleTap : null,
        onLongPress: widget.onLongPress != null ? _handleLongPress : null,
        child: AnimatedScale(
          scale: (_enabled && _pressed) ? widget.pressedScale : 1.0,
          duration: AppMotion.effective(context, AppMotion.fast),
          curve: AppMotion.easeOut,
          child: child,
        ),
      ),
    );
  }
}
