import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';

import 'enum_labels.dart';

/// Shared row for displaying a [SpaceSummary] in Overview and Spaces lists.
class SpaceSummaryTile extends StatelessWidget {
  final SpaceSummary summary;
  final bool trimZeroDecimals;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMoreTap;

  const SpaceSummaryTile({
    super.key,
    required this.summary,
    this.trimZeroDecimals = true,
    this.onTap,
    this.onLongPress,
    this.onMoreTap,
  });

  String _subtitle() {
    final s = summary.space;
    final curr = s.currencyCode;
    return switch (s.kind) {
      SpaceKind.personal => s.description.isNotEmpty
          ? s.description
          : 'Personal ledger',
      SpaceKind.split =>
        '${summary.memberCount} ${summary.memberCount == 1 ? 'person' : 'people'}, '
            '${Money(summary.totalSpentMinor, curr).format(trimZeroDecimals: trimZeroDecimals)} spent',
      SpaceKind.collection =>
        '${summary.paidRowCount}/${summary.totalRowCount} paid',
      SpaceKind.plan => s.targetMinor != null && s.targetMinor! > 0
          ? '${Money(summary.totalSpentMinor, curr).format(trimZeroDecimals: trimZeroDecimals)} of '
              '${Money(s.targetMinor!, curr).format(trimZeroDecimals: trimZeroDecimals)}'
          : '${summary.memberCount} ${summary.memberCount == 1 ? 'person' : 'people'}, ${s.kind.label}',
    };
  }

  Widget _trailing(AppPalette palette, ThemeData theme) {
    final s = summary.space;
    final curr = s.currencyCode;
    switch (s.kind) {
      case SpaceKind.split:
        if (summary.userNetMinor == 0) {
          return Text(
            'Settled',
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.inkMuted,
              fontWeight: FontWeight.w500,
            ),
          );
        }
        return AnimatedAmount(
          money: Money(summary.userNetMinor, curr),
          showSign: true,
          colorBySign: true,
          trimZeroDecimals: trimZeroDecimals,
          style: AppTypography.amountBody(palette),
        );
      case SpaceKind.collection:
        return AnimatedAmount(
          money: Money(summary.totalCollectedMinor, curr),
          trimZeroDecimals: trimZeroDecimals,
          style: AppTypography.amountBody(palette),
          color: palette.inkPrimary,
        );
      case SpaceKind.personal:
      case SpaceKind.plan:
        return AnimatedAmount(
          money: Money(summary.totalSpentMinor, curr),
          trimZeroDecimals: trimZeroDecimals,
          style: AppTypography.amountBody(palette),
          color: palette.inkPrimary,
        );
    }
  }

  double? _progress() {
    final s = summary.space;
    if (s.kind == SpaceKind.collection) {
      if (s.targetMinor != null && s.targetMinor! > 0) {
        return (summary.totalCollectedMinor / s.targetMinor!).clamp(0.0, 1.0);
      }
      if (summary.totalRowCount > 0) {
        return (summary.paidRowCount / summary.totalRowCount).clamp(0.0, 1.0);
      }
    }
    if (s.kind == SpaceKind.plan &&
        s.targetMinor != null &&
        s.targetMinor! > 0) {
      return (summary.totalSpentMinor / s.targetMinor!).clamp(0.0, 1.0);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final s = summary.space;
    final progress = _progress();
    final tint = palette.tintFor(s.colorKey);

    return TactilePressable(
      onTap: onTap,
      onLongPress: onLongPress,
      pressedScale: 0.99,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            SpaceEdgeMarker(colorKey: s.colorKey, height: 38),
            const SizedBox(width: AppSpacing.md),
            SpaceBadge(
              iconKey: s.iconKey,
              colorKey: s.colorKey,
              size: 40,
              iconSize: 20,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          s.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      if (s.isLocked) ...[
                        const SizedBox(width: AppSpacing.xs),
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 14,
                          color: palette.planned,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _subtitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: AppSpacing.xs + 2),
                    ClipRRect(
                      borderRadius: AppRadii.pillBorder,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 4,
                        backgroundColor: palette.surfaceRaised,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          s.kind == SpaceKind.plan &&
                                  s.targetMinor != null &&
                                  summary.totalSpentMinor > s.targetMinor!
                              ? palette.outflow
                              : tint.foreground,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 132),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: _trailing(palette, theme),
              ),
            ),
            if (onMoreTap != null) ...[
              const SizedBox(width: AppSpacing.xs),
              IconButton(
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: palette.inkMuted,
                ),
                tooltip: 'Space actions',
                visualDensity: VisualDensity.compact,
                onPressed: onMoreTap,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
