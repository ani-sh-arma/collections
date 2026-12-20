import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../tokens/tokens.dart';

/// Circular initials avatar for a member or contact.
///
/// Renders a restrained `1.5px` accent ring when [isSelf] is `true`.
class PersonAvatar extends StatelessWidget {
  final String name;
  final String? colorKey;
  final bool isSelf;
  final double size;

  const PersonAvatar({
    super.key,
    required this.name,
    this.colorKey,
    this.isSelf = false,
    this.size = 40,
  });

  static String initialsFor(String rawName) {
    final parts = rawName
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      return '?';
    }
    if (parts.length == 1) {
      return parts.first.characters.first.toUpperCase();
    }
    final first = parts.first.characters.first;
    final last = parts.last.characters.first;
    return '$first$last'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tint = palette.tintFor(colorKey);
    final initials = initialsFor(name);

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.subtleFill,
        shape: BoxShape.circle,
        border: isSelf ? Border.all(color: palette.accent, width: 1.5) : null,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          initials,
          maxLines: 1,
          style: TextStyle(
            fontFamily: appFontFamily,
            fontWeight: FontWeight.w600,
            fontSize: (size * 0.36).clamp(10.0, 24.0),
            height: 1.0,
            color: tint.foreground,
          ),
        ),
      ),
    );
  }
}
