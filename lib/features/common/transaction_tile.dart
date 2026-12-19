import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';

import 'enum_labels.dart';

/// Shared hairline-clean row for displaying a [TransactionWithDetails] in
/// Overview and Space Activity lists.
class TransactionTile extends StatelessWidget {
  final TransactionWithDetails details;
  final Category? category;
  final String? spaceTitle;
  final Map<String, String> personNames;
  final bool trimZeroDecimals;
  final VoidCallback? onTap;

  const TransactionTile({
    super.key,
    required this.details,
    this.category,
    this.spaceTitle,
    this.personNames = const {},
    this.trimZeroDecimals = true,
    this.onTap,
  });

  String _buildSubtitle() {
    final tx = details.transaction;
    final parts = <String>[];

    if (spaceTitle != null && spaceTitle!.isNotEmpty) {
      parts.add(spaceTitle!);
    }

    if (tx.type == TransactionType.poolIn) {
      parts.add('Pool fund');
      if (details.payments.length > 1) {
        parts.add('${details.payments.length} contributors');
      } else if (details.payments.length == 1) {
        final contributorName = personNames[details.payments.first.personId];
        if (contributorName != null && contributorName.isNotEmpty) {
          parts.add(contributorName);
        }
      }
      parts.add(tx.paymentMethod.label);
      return parts.join(', ');
    }

    if (tx.type == TransactionType.poolOut) {
      parts.add('Pool expense');
      if (category != null && spaceTitle == null) {
        parts.add(category!.name);
      } else {
        parts.add(tx.paymentMethod.label);
      }
      return parts.join(', ');
    }

    if (details.payments.length > 1) {
      parts.add('${details.payments.length} payers');
    } else if (details.payments.length == 1 && tx.splitMode != SplitMode.none) {
      final payerName =
          personNames[details.payments.first.personId] ?? 'Someone';
      parts.add('Paid by $payerName');
    } else {
      parts.add(tx.paymentMethod.label);
    }

    if (tx.splitMode != SplitMode.none && details.splits.isNotEmpty) {
      parts.add('${tx.splitMode.label} (${details.splits.length})');
    } else if (category != null && spaceTitle == null) {
      parts.add(category!.name);
    }

    return parts.join(', ');
  }

  Color _amountColor(AppPalette palette) {
    final tx = details.transaction;
    return switch (tx.type) {
      TransactionType.income || TransactionType.poolIn => palette.inflow,
      TransactionType.expense || TransactionType.poolOut => palette.inkPrimary,
      TransactionType.iou => palette.planned,
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final tx = details.transaction;
    final isInflow =
        tx.type == TransactionType.income || tx.type == TransactionType.poolIn;

    return TactilePressable(
      onTap: onTap,
      pressedScale: 0.99,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            SpaceBadge(
              iconKey: category?.iconKey ?? _fallbackIconForType(tx.type),
              colorKey: category?.colorKey ?? _fallbackColorForType(tx.type),
              size: 40,
              iconSize: 20,
              borderRadius: AppRadii.md,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tx.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _buildSubtitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 132),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: AnimatedAmount(
                  money: Money(tx.amountMinor, tx.currencyCode),
                  showSign: isInflow,
                  trimZeroDecimals: trimZeroDecimals,
                  style: AppTypography.amountBody(palette),
                  color: _amountColor(palette),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _fallbackIconForType(TransactionType type) => switch (type) {
        TransactionType.income => 'payments',
        TransactionType.poolIn => 'savings',
        TransactionType.poolOut => 'receipt_long',
        TransactionType.iou => 'payments',
        TransactionType.expense => 'category',
      };

  String _fallbackColorForType(TransactionType type) => switch (type) {
        TransactionType.income || TransactionType.poolIn => 'jade',
        TransactionType.iou => 'amber',
        TransactionType.expense || TransactionType.poolOut => 'slate',
      };
}
