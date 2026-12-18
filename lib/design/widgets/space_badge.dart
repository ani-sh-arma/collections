import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../tokens/tokens.dart';

/// Rounded square icon badge tinted using a persisted space/category color key.
class SpaceBadge extends StatelessWidget {
  final String? iconKey;
  final String? colorKey;
  final double size;
  final double? iconSize;
  final double borderRadius;

  const SpaceBadge({
    super.key,
    required this.iconKey,
    required this.colorKey,
    this.size = 40,
    this.iconSize,
    this.borderRadius = AppRadii.md,
  });

  @override
  Widget build(BuildContext context) {
    final tint = context.palette.tintFor(colorKey);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.subtleFill,
        borderRadius: BorderRadius.all(Radius.circular(borderRadius)),
      ),
      alignment: Alignment.center,
      child: Icon(
        AppIcons.forKey(iconKey),
        size: iconSize ?? (size * 0.5),
        color: tint.foreground,
      ),
    );
  }
}

/// Crisp vertical pill bar marking a row's associated space color.
class SpaceEdgeMarker extends StatelessWidget {
  final String? colorKey;
  final double width;
  final double height;

  const SpaceEdgeMarker({
    super.key,
    required this.colorKey,
    this.width = 3,
    this.height = 36,
  });

  @override
  Widget build(BuildContext context) {
    final tint = context.palette.tintFor(colorKey);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: tint.foreground,
        borderRadius: AppRadii.pillBorder,
      ),
    );
  }
}
