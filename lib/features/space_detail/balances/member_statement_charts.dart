import 'dart:math' as math;

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import 'member_statement.dart';

const String _minusSign = '−';

String _formatMoney(
  int minor,
  String currencyCode, {
  bool trimZeroDecimals = true,
  String? locale,
}) {
  return Money(minor, currencyCode).format(
    locale: locale,
    trimZeroDecimals: trimZeroDecimals,
  );
}

String _formatSignedMoney(
  int minor,
  String currencyCode, {
  bool trimZeroDecimals = true,
  String? locale,
}) {
  if (minor > 0) {
    return '+${_formatMoney(minor, currencyCode, trimZeroDecimals: trimZeroDecimals, locale: locale)}';
  }
  if (minor < 0) {
    return '$_minusSign${_formatMoney(-minor, currencyCode, trimZeroDecimals: trimZeroDecimals, locale: locale)}';
  }
  return _formatMoney(
    0,
    currencyCode,
    trimZeroDecimals: trimZeroDecimals,
    locale: locale,
  );
}

String _formatCompactMoney(
  int minor,
  String currencyCode, {
  bool signed = false,
}) {
  final info = CurrencyInfo.of(currencyCode);
  final divisor = math.pow(10, info.decimalDigits).toDouble();
  final absMajor = (minor.abs() / divisor);
  final sign = minor < 0
      ? _minusSign
      : (signed && minor > 0 ? '+' : '');

  String numPart;
  if (info.code == 'INR') {
    if (absMajor >= 10000000) {
      numPart = '${_trimNum(absMajor / 10000000)}Cr';
    } else if (absMajor >= 100000) {
      numPart = '${_trimNum(absMajor / 100000)}L';
    } else if (absMajor >= 1000) {
      numPart = '${_trimNum(absMajor / 1000)}k';
    } else {
      numPart = _trimNum(absMajor);
    }
  } else {
    if (absMajor >= 1000000) {
      numPart = '${_trimNum(absMajor / 1000000)}M';
    } else if (absMajor >= 1000) {
      numPart = '${_trimNum(absMajor / 1000)}k';
    } else {
      numPart = _trimNum(absMajor);
    }
  }
  return '$sign${info.symbol}$numPart';
}

String _trimNum(double value) {
  final fixed = value >= 100 ? value.round().toString() : value.toStringAsFixed(1);
  return fixed.endsWith('.0') ? fixed.substring(0, fixed.length - 2) : fixed;
}

String _formatPercent(int value, int total) {
  if (total <= 0 || value <= 0) return '0%';
  final pct = (value / total) * 100;
  if (pct < 1) return '<1%';
  return '${pct.round()}%';
}

String? _cleanUpi(String? raw) {
  final trimmed = raw?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

String? _formatDateSpan(MemberStatement statement) {
  final startMs = statement.earliestExpenseMs;
  final endMs = statement.latestExpenseMs;
  if (startMs == null || endMs == null) return null;

  final start = DateTime.fromMillisecondsSinceEpoch(startMs);
  final end = DateTime.fromMillisecondsSinceEpoch(endMs);
  final sameDay = start.year == end.year &&
      start.month == end.month &&
      start.day == end.day;

  if (sameDay) {
    return DateFormat('d MMM').format(start);
  }
  if (start.year == end.year) {
    return '${DateFormat('d MMM').format(start)} – ${DateFormat('d MMM').format(end)}';
  }
  return '${DateFormat('d MMM yyyy').format(start)} – ${DateFormat('d MMM yyyy').format(end)}';
}

String _formatShortDayMonth(int epochMs) {
  final date = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return DateFormat('d MMM').format(date);
}

String _resolvePersonName(
  String personId, {
  required Map<String, Person> peopleById,
  MemberStatement? statement,
  bool forExport = false,
  String selfPersonId = seed.selfPersonId,
}) {
  if (forExport) {
    Person? fallbackPerson;
    if (statement != null && personId == statement.member.id) {
      fallbackPerson = statement.member;
    }
    final fromMap = peopleById[personId]?.name.trim() ?? '';
    if (fromMap.isNotEmpty || fallbackPerson != null) {
      return resolveExportPersonName(
        personId,
        peopleById: peopleById,
        selfPersonId: selfPersonId,
        fallbackPerson: fallbackPerson,
      );
    }
    if (statement != null) {
      for (final peer in statement.peers) {
        if (peer.personId == personId && peer.name.trim().isNotEmpty) {
          final trimmed = peer.name.trim();
          if (personId == selfPersonId && isDefaultSelfName(trimmed)) {
            return defaultExportSenderLabel;
          }
          return trimmed;
        }
      }
    }
    return personId == selfPersonId ? defaultExportSenderLabel : 'Member';
  }
  final fromMap = peopleById[personId]?.name;
  if (fromMap != null && fromMap.isNotEmpty) return fromMap;
  if (statement != null) {
    if (personId == statement.member.id && statement.member.name.isNotEmpty) {
      return statement.member.name;
    }
    for (final peer in statement.peers) {
      if (peer.personId == personId && peer.name.isNotEmpty) {
        return peer.name;
      }
    }
  }
  return 'Member';
}

String _resolveMemberDisplayName(
  MemberStatement statement, {
  required Map<String, Person> peopleById,
  required bool forExport,
  required String selfPersonId,
}) {
  if (!forExport) return statement.member.name;
  return resolveExportPersonName(
    statement.member.id,
    peopleById: peopleById,
    selfPersonId: selfPersonId,
    fallbackPerson: statement.member,
  );
}

String _expenseCountLabel(int count) =>
    count == 1 ? '1 expense' : '$count expenses';

class _StatementCard extends StatelessWidget {
  final Widget child;

  const _StatementCard({
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: child,
      ),
    );
  }
}

class _AmountDisplay extends StatelessWidget {
  final Money money;
  final TextStyle style;
  final Color color;
  final bool forExport;
  final bool trimZeroDecimals;
  final String? locale;
  final TextAlign? textAlign;

  const _AmountDisplay({
    required this.money,
    required this.style,
    required this.color,
    required this.forExport,
    required this.trimZeroDecimals,
    this.locale,
    this.textAlign,
  });

  @override
  Widget build(BuildContext context) {
    if (forExport) {
      return Text(
        money.format(locale: locale, trimZeroDecimals: trimZeroDecimals),
        maxLines: 1,
        softWrap: false,
        textAlign: textAlign,
        style: style.tabular.copyWith(color: color),
      );
    }
    return AnimatedAmount(
      money: money,
      locale: locale,
      trimZeroDecimals: trimZeroDecimals,
      style: style,
      color: color,
      textAlign: textAlign,
    );
  }
}

/// High-clarity verdict hero card summarizing who pays whom and key KPIs.
class MemberSettlementHeroCard extends StatelessWidget {
  final MemberStatement statement;
  final Map<String, Person> peopleById;
  final String selfPersonId;
  final bool forExport;
  final bool trimZeroDecimals;
  final String? locale;

  const MemberSettlementHeroCard({
    super.key,
    required this.statement,
    this.peopleById = const {},
    this.selfPersonId = seed.selfPersonId,
    this.forExport = false,
    this.trimZeroDecimals = true,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final currency = statement.space.currencyCode;
    final dateSpan = _formatDateSpan(statement);
    final memberDisplayName = _resolveMemberDisplayName(
      statement,
      peopleById: peopleById,
      forExport: forExport,
      selfPersonId: selfPersonId,
    );

    final Color headerTint;
    final Color stripColor;
    final Color verdictColor;
    if (statement.isSettled) {
      headerTint = palette.accentSubtle;
      stripColor = palette.inflow;
      verdictColor = palette.inflow;
    } else if (statement.memberOwes) {
      headerTint = palette.outflowSubtle;
      stripColor = palette.outflow;
      verdictColor = palette.outflow;
    } else if (statement.memberGetsBack) {
      headerTint = palette.inflowSubtle;
      stripColor = palette.inflow;
      verdictColor = palette.inflow;
    } else {
      headerTint = palette.accentSubtle;
      stripColor = palette.accent;
      verdictColor = palette.accent;
    }

    final subtitleParts = <String>[
      statement.space.title,
      if (dateSpan != null) dateSpan,
    ];

    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.lg - 1)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(height: 3.5, color: stripColor),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    headerTint.withValues(
                      alpha: palette.brightness == Brightness.dark ? 0.92 : 0.85,
                    ),
                    palette.surface,
                  ],
                  stops: const [0.0, 1.0],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        PersonAvatar(
                          name: memberDisplayName,
                          colorKey: statement.member.avatarColorKey,
                          size: 48,
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                memberDisplayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitleParts.join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: palette.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    _HeroVerdictSection(
                      statement: statement,
                      memberDisplayName: memberDisplayName,
                      peopleById: peopleById,
                      selfPersonId: selfPersonId,
                      verdictColor: verdictColor,
                      currency: currency,
                      forExport: forExport,
                      trimZeroDecimals: trimZeroDecimals,
                      locale: locale,
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: palette.hairline),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.md,
              ),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    Expanded(
                      child: _HeroKpiCell(
                        label: 'Paid',
                        money: Money(statement.memberPaidMinor, currency),
                        color: palette.inkPrimary,
                        forExport: forExport,
                        trimZeroDecimals: trimZeroDecimals,
                        locale: locale,
                      ),
                    ),
                    VerticalDivider(width: 1, color: palette.hairline),
                    Expanded(
                      child: _HeroKpiCell(
                        label: 'Total share',
                        money: Money(statement.memberShareMinor, currency),
                        color: palette.inkPrimary,
                        forExport: forExport,
                        trimZeroDecimals: trimZeroDecimals,
                        locale: locale,
                      ),
                    ),
                    VerticalDivider(width: 1, color: palette.hairline),
                    Expanded(
                      child: _HeroKpiCell(
                        label: 'Trip total',
                        money: Money(statement.tripTotalExpenseMinor, currency),
                        color: palette.inkSecondary,
                        forExport: forExport,
                        trimZeroDecimals: trimZeroDecimals,
                        locale: locale,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (statement.isEquationReconciled) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm + 2,
                      vertical: AppSpacing.xs + 1,
                    ),
                    decoration: BoxDecoration(
                      color: palette.inflowSubtle,
                      borderRadius: AppRadii.pillBorder,
                      border: Border.all(
                        color: palette.inflow.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.verified_outlined,
                          size: 14,
                          color: palette.inflow,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Reconciled across ${_expenseCountLabel(statement.tripExpenseCount)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.inflow,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeroVerdictSection extends StatelessWidget {
  final MemberStatement statement;
  final String memberDisplayName;
  final Map<String, Person> peopleById;
  final String selfPersonId;
  final Color verdictColor;
  final String currency;
  final bool forExport;
  final bool trimZeroDecimals;
  final String? locale;

  const _HeroVerdictSection({
    required this.statement,
    required this.memberDisplayName,
    required this.peopleById,
    required this.selfPersonId,
    required this.verdictColor,
    required this.currency,
    required this.forExport,
    required this.trimZeroDecimals,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    if (statement.isSettled) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: palette.inflowSubtle,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.check_circle_rounded,
              size: 22,
              color: palette.inflow,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'All settled — nothing to pay',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: palette.inflow,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                _AmountDisplay(
                  money: Money(0, currency),
                  style: AppTypography.amountLarge(palette),
                  color: palette.inkPrimary,
                  forExport: forExport,
                  trimZeroDecimals: trimZeroDecimals,
                  locale: locale,
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (statement.finalTransfers.length == 1) {
      final transfer = statement.finalTransfers.first;
      final counterpartyName = _resolvePersonName(
        transfer.counterpartyId,
        peopleById: peopleById,
        statement: statement,
        forExport: forExport,
        selfPersonId: selfPersonId,
      );
      final label =
          transfer.isOutgoing ? 'Final payment' : 'Amount to receive';
      final direction = transfer.isOutgoing
          ? '$memberDisplayName pays $counterpartyName'
          : '$counterpartyName pays $memberDisplayName';
      final upiId = transfer.isOutgoing
          ? _cleanUpi(transfer.counterpartyUpiId)
          : _cleanUpi(statement.member.upiId);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: verdictColor,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _AmountDisplay(
              money: Money(transfer.amountMinor, currency),
              style: AppTypography.amountHero(palette),
              color: verdictColor,
              forExport: forExport,
              trimZeroDecimals: trimZeroDecimals,
              locale: locale,
            ),
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs + 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    transfer.isOutgoing
                        ? Icons.north_east_rounded
                        : Icons.south_west_rounded,
                    size: 16,
                    color: verdictColor,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      direction,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              if (upiId != null) _UpiPill(upiId: upiId),
            ],
          ),
        ],
      );
    }

    final summaryLabel = statement.memberOwes
        ? 'Total to pay'
        : (statement.memberGetsBack
            ? 'Total to receive'
            : 'Settlement transfers');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          summaryLabel,
          style: theme.textTheme.labelMedium?.copyWith(
            color: verdictColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: _AmountDisplay(
            money: Money(statement.netBalanceMinor.abs(), currency),
            style: AppTypography.amountHero(palette),
            color: verdictColor,
            forExport: forExport,
            trimZeroDecimals: trimZeroDecimals,
            locale: locale,
          ),
        ),
        if (statement.finalTransfers.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm + 2),
          for (var i = 0; i < statement.finalTransfers.length; i++) ...[
            _TransferBulletPill(
              transfer: statement.finalTransfers[i],
              statement: statement,
              memberDisplayName: memberDisplayName,
              peopleById: peopleById,
              selfPersonId: selfPersonId,
              forExport: forExport,
              currency: currency,
              trimZeroDecimals: trimZeroDecimals,
              locale: locale,
            ),
            if (i < statement.finalTransfers.length - 1)
              const SizedBox(height: AppSpacing.xs + 2),
          ],
        ],
      ],
    );
  }
}

class _TransferBulletPill extends StatelessWidget {
  final MemberStatementTransfer transfer;
  final MemberStatement statement;
  final String memberDisplayName;
  final Map<String, Person> peopleById;
  final String selfPersonId;
  final bool forExport;
  final String currency;
  final bool trimZeroDecimals;
  final String? locale;

  const _TransferBulletPill({
    required this.transfer,
    required this.statement,
    required this.memberDisplayName,
    required this.peopleById,
    required this.selfPersonId,
    required this.forExport,
    required this.currency,
    required this.trimZeroDecimals,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final accent = transfer.isOutgoing ? palette.outflow : palette.inflow;
    final counterpartyName = _resolvePersonName(
      transfer.counterpartyId,
      peopleById: peopleById,
      statement: statement,
      forExport: forExport,
      selfPersonId: selfPersonId,
    );
    final direction = transfer.isOutgoing
        ? '$memberDisplayName pays $counterpartyName'
        : '$counterpartyName pays $memberDisplayName';
    final upiId = transfer.isOutgoing
        ? _cleanUpi(transfer.counterpartyUpiId)
        : _cleanUpi(statement.member.upiId);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 2,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: palette.surfaceRaised,
        borderRadius: AppRadii.smBorder,
        border: Border.all(color: palette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  direction,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.inkPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                _formatMoney(
                  transfer.amountMinor,
                  currency,
                  trimZeroDecimals: trimZeroDecimals,
                  locale: locale,
                ),
                style: AppTypography.amountSmall(palette).copyWith(
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (upiId != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Padding(
              padding: const EdgeInsets.only(left: 14),
              child: _UpiPill(upiId: upiId),
            ),
          ],
        ],
      ),
    );
  }
}

class _UpiPill extends StatelessWidget {
  final String upiId;

  const _UpiPill({required this.upiId});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.pillBorder,
        border: Border.all(color: palette.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.account_balance_wallet_outlined,
            size: 12,
            color: palette.accent,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              upiId,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.inkSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroKpiCell extends StatelessWidget {
  final String label;
  final Money money;
  final Color color;
  final bool forExport;
  final bool trimZeroDecimals;
  final String? locale;

  const _HeroKpiCell({
    required this.label,
    required this.money,
    required this.color,
    required this.forExport,
    required this.trimZeroDecimals,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs + 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.inkMuted,
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: _AmountDisplay(
              money: money,
              style: AppTypography.amountBody(palette),
              color: color,
              forExport: forExport,
              trimZeroDecimals: trimZeroDecimals,
              locale: locale,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

class _WaterfallStep {
  final String label;
  final int startMinor;
  final int endMinor;
  final int displayMinor;
  final bool signedDisplay;
  final Color color;
  final bool isFinal;

  const _WaterfallStep({
    required this.label,
    required this.startMinor,
    required this.endMinor,
    required this.displayMinor,
    required this.signedDisplay,
    required this.color,
    this.isFinal = false,
  });
}

/// Waterfall bridge chart explaining step-by-step how the final balance is
/// derived from Paid, Share, and any recorded settlements.
class BalanceWaterfallCard extends StatelessWidget {
  final MemberStatement statement;
  final bool trimZeroDecimals;
  final String? locale;

  const BalanceWaterfallCard({
    super.key,
    required this.statement,
    this.trimZeroDecimals = true,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final currency = statement.space.currencyCode;

    final afterShare = statement.memberPaidMinor - statement.memberShareMinor;
    final settlementAdj = statement.netSettlementAdjustmentMinor;
    final finalColor = statement.netBalanceMinor > 0
        ? palette.inflow
        : (statement.netBalanceMinor < 0 ? palette.outflow : palette.inkMuted);

    final steps = <_WaterfallStep>[
      _WaterfallStep(
        label: 'Paid',
        startMinor: 0,
        endMinor: statement.memberPaidMinor,
        displayMinor: statement.memberPaidMinor,
        signedDisplay: false,
        color: palette.inflow,
      ),
      _WaterfallStep(
        label: 'Share',
        startMinor: statement.memberPaidMinor,
        endMinor: afterShare,
        displayMinor: -statement.memberShareMinor,
        signedDisplay: true,
        color: palette.outflow,
      ),
      if (settlementAdj != 0)
        _WaterfallStep(
          label: 'Settled',
          startMinor: afterShare,
          endMinor: afterShare + settlementAdj,
          displayMinor: settlementAdj,
          signedDisplay: true,
          color: palette.accent,
        ),
      _WaterfallStep(
        label: 'Final',
        startMinor: 0,
        endMinor: statement.netBalanceMinor,
        displayMinor: statement.netBalanceMinor,
        signedDisplay: true,
        color: finalColor,
        isFinal: true,
      ),
    ];

    String fmt(int m) => _formatMoney(
          m,
          currency,
          trimZeroDecimals: trimZeroDecimals,
          locale: locale,
        );
    final signedFinal = _formatSignedMoney(
      statement.netBalanceMinor,
      currency,
      trimZeroDecimals: trimZeroDecimals,
      locale: locale,
    );
    final outcomeSuffix = statement.netBalanceMinor < 0
        ? ' (owes)'
        : (statement.netBalanceMinor > 0 ? ' (gets back)' : ' (settled)');

    final equationSpans = <InlineSpan>[
      TextSpan(
        text: 'Paid ',
        style: TextStyle(color: palette.inkSecondary),
      ),
      TextSpan(
        text: fmt(statement.memberPaidMinor),
        style: TextStyle(
          color: palette.inflow,
          fontWeight: FontWeight.w600,
        ),
      ),
      TextSpan(
        text: '  $_minusSign  Share ',
        style: TextStyle(color: palette.inkSecondary),
      ),
      TextSpan(
        text: fmt(statement.memberShareMinor),
        style: TextStyle(
          color: palette.outflow,
          fontWeight: FontWeight.w600,
        ),
      ),
      if (statement.settlementsPaidMinor > 0) ...[
        TextSpan(
          text: '  +  Settled ',
          style: TextStyle(color: palette.inkSecondary),
        ),
        TextSpan(
          text: fmt(statement.settlementsPaidMinor),
          style: TextStyle(
            color: palette.accent,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
      if (statement.settlementsReceivedMinor > 0) ...[
        TextSpan(
          text: '  $_minusSign  Received ',
          style: TextStyle(color: palette.inkSecondary),
        ),
        TextSpan(
          text: fmt(statement.settlementsReceivedMinor),
          style: TextStyle(
            color: palette.accent,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
      TextSpan(
        text: '  =  ',
        style: TextStyle(color: palette.inkSecondary),
      ),
      TextSpan(
        text: '$signedFinal$outcomeSuffix',
        style: TextStyle(
          color: finalColor,
          fontWeight: FontWeight.w700,
        ),
      ),
    ];

    return _StatementCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Balance bridge',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 2),
          Text(
            'How paid amount and share add up to the final balance',
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.inkSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return Semantics(
                label:
                    'Balance bridge chart: Paid ${fmt(statement.memberPaidMinor)}, minus Share ${fmt(statement.memberShareMinor)}, equals $signedFinal$outcomeSuffix',
                child: SizedBox(
                  width: width,
                  height: 196,
                  child: CustomPaint(
                    size: Size(width, 196),
                    painter: _BalanceWaterfallPainter(
                      steps: steps,
                      currencyCode: currency,
                      trimZeroDecimals: trimZeroDecimals,
                      locale: locale,
                      zeroLabel: '${CurrencyInfo.of(currency).symbol.trim()}0',
                      baselineColor: palette.inkMuted.withValues(alpha: 0.45),
                      connectorColor: palette.inkMuted.withValues(alpha: 0.5),
                      gridColor: palette.hairline,
                      labelColor: palette.inkSecondary,
                      finalLabelColor: palette.inkPrimary,
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 2,
            ),
            decoration: BoxDecoration(
              color: palette.surfaceRaised,
              borderRadius: AppRadii.mdBorder,
            ),
            child: Text.rich(
              TextSpan(
                style: AppTypography.amountSmall(palette).copyWith(
                  height: 1.45,
                ),
                children: equationSpans,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          if (statement.unsplitSelfExpenseMinor > 0) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: palette.inkMuted,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Personal unsplit spend (${fmt(statement.unsplitSelfExpenseMinor)}) cancels out: '
                    '+${fmt(statement.unsplitSelfExpenseMinor)} $_minusSign ${fmt(statement.unsplitSelfExpenseMinor)} = ${fmt(0)}.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkMuted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _BalanceWaterfallPainter extends CustomPainter {
  final List<_WaterfallStep> steps;
  final String currencyCode;
  final bool trimZeroDecimals;
  final String? locale;
  final String zeroLabel;
  final Color baselineColor;
  final Color connectorColor;
  final Color gridColor;
  final Color labelColor;
  final Color finalLabelColor;

  const _BalanceWaterfallPainter({
    required this.steps,
    required this.currencyCode,
    required this.trimZeroDecimals,
    this.locale,
    required this.zeroLabel,
    required this.baselineColor,
    required this.connectorColor,
    required this.gridColor,
    required this.labelColor,
    required this.finalLabelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (steps.isEmpty || size.width <= 0 || size.height <= 0) return;

    const topValueSpace = 22.0;
    const bottomValueSpace = 22.0;
    const bottomCategorySpace = 24.0;
    const rightPad = 2.0;

    final zeroAxisTp = _buildTextPainter(
      zeroLabel,
      style: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 10,
        fontWeight: FontWeight.w500,
        color: labelColor,
      ).tabular,
      maxWidth: 40,
    );
    final leftPad = math.max(24.0, zeroAxisTp.width + 8.0);

    final plotLeft = leftPad;
    final plotRight = math.max(plotLeft + 1.0, size.width - rightPad);
    final plotWidth = plotRight - plotLeft;
    final plotTop = topValueSpace;
    final plotBottom = math.max(
      plotTop + 1.0,
      size.height - bottomValueSpace - bottomCategorySpace,
    );
    final plotHeight = plotBottom - plotTop;

    var minVal = 0;
    var maxVal = 0;
    for (final step in steps) {
      minVal = math.min(minVal, math.min(step.startMinor, step.endMinor));
      maxVal = math.max(maxVal, math.max(step.startMinor, step.endMinor));
    }

    final range = maxVal - minVal;
    double yOf(int minor) {
      if (range <= 0) return plotTop + plotHeight * 0.5;
      return plotTop + ((maxVal - minor) / range) * plotHeight;
    }

    final zeroY = yOf(0);

    // Subtle hairline top & bottom reference bounds when non-zero range exists.
    if (range > 0) {
      final refPaint = Paint()
        ..color = gridColor.withValues(alpha: 0.65)
        ..strokeWidth = 1;
      if (maxVal > 0) {
        canvas.drawLine(
          Offset(plotLeft, plotTop),
          Offset(plotRight, plotTop),
          refPaint,
        );
      }
      if (minVal < 0) {
        canvas.drawLine(
          Offset(plotLeft, plotBottom),
          Offset(plotRight, plotBottom),
          refPaint,
        );
      }
    }

    // Horizontal baseline at 0.
    final basePaint = Paint()
      ..color = baselineColor
      ..strokeWidth = 1.25;
    canvas.drawLine(
      Offset(plotLeft, zeroY),
      Offset(plotRight, zeroY),
      basePaint,
    );
    zeroAxisTp.paint(
      canvas,
      Offset(leftPad - zeroAxisTp.width - 5, zeroY - zeroAxisTp.height / 2),
    );
    zeroAxisTp.dispose();

    final slotWidth = plotWidth / steps.length;
    final barWidth = (slotWidth * 0.56).clamp(22.0, 56.0);
    final labelMaxWidth = math.max(12.0, slotWidth - 4.0);

    final dashedPaint = Paint()
      ..color = connectorColor
      ..strokeWidth = 1.1;

    for (var i = 0; i < steps.length; i++) {
      final step = steps[i];
      final centerX = plotLeft + slotWidth * i + slotWidth / 2;
      final left = centerX - barWidth / 2;
      final right = centerX + barWidth / 2;

      final yStart = yOf(step.startMinor);
      final yEnd = yOf(step.endMinor);
      final rawTop = math.min(yStart, yEnd);
      final rawBottom = math.max(yStart, yEnd);
      final isZero = step.startMinor == step.endMinor;

      final double barTop;
      final double barBottom;
      if (isZero) {
        barTop = yEnd - 1.5;
        barBottom = yEnd + 1.5;
      } else if (rawBottom - rawTop < 4.0) {
        if (step.endMinor >= step.startMinor) {
          barBottom = rawBottom;
          barTop = rawBottom - 4.0;
        } else {
          barTop = rawTop;
          barBottom = rawTop + 4.0;
        }
      } else {
        barTop = rawTop;
        barBottom = rawBottom;
      }

      // Dashed connector to the next step's anchor.
      if (i < steps.length - 1) {
        final nextCenterX = plotLeft + slotWidth * (i + 1) + slotWidth / 2;
        final nextLeft = nextCenterX - barWidth / 2;
        final connectorY = yEnd;
        _drawDashedLine(
          canvas,
          Offset(right + 2, connectorY),
          Offset(nextLeft - 2, connectorY),
          dashedPaint,
        );
      }

      final barPaint = Paint()
        ..color = step.color
        ..style = PaintingStyle.fill;

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, barTop, right, barBottom),
          const Radius.circular(5),
        ),
        barPaint,
      );

      // Value label positioned cleanly above positive/rising bars or below negative/falling bars.
      final placeAbove = step.isFinal
          ? step.endMinor >= 0
          : step.endMinor >= step.startMinor;
      final valueText = _fitValueLabel(
        step.displayMinor,
        signed: step.signedDisplay,
        maxWidth: labelMaxWidth,
        color: isZero ? labelColor : step.color,
        bold: step.isFinal,
      );
      final valueX = (centerX - valueText.width / 2)
          .clamp(plotLeft, math.max(plotLeft, plotRight - valueText.width))
          .toDouble();
      final valueY = placeAbove
          ? math.max(0.0, barTop - valueText.height - 4.0)
          : math.min(
              size.height - bottomCategorySpace - valueText.height - 2.0,
              barBottom + 4.0,
            );
      valueText.paint(canvas, Offset(valueX, valueY));
      valueText.dispose();

      // Category label along bottom.
      final catTp = _buildTextPainter(
        step.label,
        style: TextStyle(
          fontFamily: appFontFamily,
          fontSize: 11,
          fontWeight: step.isFinal ? FontWeight.w700 : FontWeight.w500,
          color: step.isFinal ? finalLabelColor : labelColor,
        ),
        maxWidth: labelMaxWidth,
      );
      final catX = (centerX - catTp.width / 2)
          .clamp(plotLeft, math.max(plotLeft, plotRight - catTp.width))
          .toDouble();
      catTp.paint(canvas, Offset(catX, size.height - bottomCategorySpace + 6));
      catTp.dispose();
    }
  }

  TextPainter _fitValueLabel(
    int minor, {
    required bool signed,
    required double maxWidth,
    required Color color,
    required bool bold,
  }) {
    final full = signed
        ? _formatSignedMoney(
            minor,
            currencyCode,
            trimZeroDecimals: trimZeroDecimals,
            locale: locale,
          )
        : _formatMoney(
            minor,
            currencyCode,
            trimZeroDecimals: trimZeroDecimals,
            locale: locale,
          );
    final weight = bold ? FontWeight.w700 : FontWeight.w600;

    for (final fontSize in const [10.5, 9.5]) {
      final tp = _buildTextPainter(
        full,
        style: TextStyle(
          fontFamily: appFontFamily,
          fontSize: fontSize,
          fontWeight: weight,
          color: color,
        ).tabular,
        maxWidth: double.infinity,
      );
      if (tp.width <= maxWidth) return tp;
      tp.dispose();
    }

    final compact = _formatCompactMoney(
      minor,
      currencyCode,
      signed: signed,
    );
    final compactTp = _buildTextPainter(
      compact,
      style: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 10.0,
        fontWeight: weight,
        color: color,
      ).tabular,
      maxWidth: maxWidth,
    );
    return compactTp;
  }

  TextPainter _buildTextPainter(
    String text, {
    required TextStyle style,
    required double maxWidth,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    return tp;
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint,
  ) {
    final distance = end.dx - start.dx;
    if (distance <= 0) return;
    const dash = 3.5;
    const gap = 3.0;
    var x = start.dx;
    while (x < end.dx) {
      final nextX = math.min(x + dash, end.dx);
      canvas.drawLine(Offset(x, start.dy), Offset(nextX, start.dy), paint);
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _BalanceWaterfallPainter oldDelegate) {
    if (oldDelegate.steps.length != steps.length ||
        oldDelegate.currencyCode != currencyCode ||
        oldDelegate.trimZeroDecimals != trimZeroDecimals ||
        oldDelegate.zeroLabel != zeroLabel ||
        oldDelegate.baselineColor != baselineColor ||
        oldDelegate.connectorColor != connectorColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.labelColor != labelColor ||
        oldDelegate.finalLabelColor != finalLabelColor) {
      return true;
    }
    for (var i = 0; i < steps.length; i++) {
      final a = oldDelegate.steps[i];
      final b = steps[i];
      if (a.label != b.label ||
          a.startMinor != b.startMinor ||
          a.endMinor != b.endMinor ||
          a.displayMinor != b.displayMinor ||
          a.color != b.color) {
        return true;
      }
    }
    return false;
  }
}

/// Paired horizontal bar comparison showing Paid vs Fair Share for every member.
class TripPaidVsShareCard extends StatelessWidget {
  final MemberStatement statement;
  final Map<String, Person> peopleById;
  final String selfPersonId;
  final bool forExport;
  final bool trimZeroDecimals;
  final String? locale;

  const TripPaidVsShareCard({
    super.key,
    required this.statement,
    this.peopleById = const {},
    this.selfPersonId = seed.selfPersonId,
    this.forExport = false,
    this.trimZeroDecimals = true,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final currency = statement.space.currencyCode;
    final total = statement.tripTotalExpenseMinor;
    final memberDisplayName = _resolveMemberDisplayName(
      statement,
      peopleById: peopleById,
      forExport: forExport,
      selfPersonId: selfPersonId,
    );

    final memberRatio =
        total <= 0 ? 0.0 : (statement.memberPaidMinor / total).clamp(0.0, 1.0);
    final othersRatio = total <= 0 ? 0.0 : (1.0 - memberRatio).clamp(0.0, 1.0);
    final memberPct = total <= 0 ? 0 : (memberRatio * 100).round();
    final othersPct = total <= 0 ? 0 : (100 - memberPct).clamp(0, 100);

    var globalMax = 0;
    for (final peer in statement.peers) {
      globalMax = math.max(globalMax, math.max(peer.paidMinor, peer.shareMinor));
    }

    String fmt(int m) => _formatMoney(
          m,
          currency,
          trimZeroDecimals: trimZeroDecimals,
          locale: locale,
        );

    return _StatementCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Paid vs fair share',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 2),
          Text(
            'Total trip spend: ${fmt(total)}',
            style: AppTypography.amountSmall(palette).copyWith(
              color: palette.inkSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ClipRRect(
            borderRadius: AppRadii.pillBorder,
            child: Container(
              height: 8,
              color: palette.surfaceRaised,
              child: total <= 0
                  ? null
                  : Row(
                      children: [
                        if (memberRatio > 0)
                          Expanded(
                            flex: math.max(1, (memberRatio * 1000).round()),
                            child: Container(color: palette.inflow),
                          ),
                        if (memberRatio > 0 && othersRatio > 0)
                          const SizedBox(width: 2),
                        if (othersRatio > 0)
                          Expanded(
                            flex: math.max(1, (othersRatio * 1000).round()),
                            child: Container(
                              color: palette.inkMuted.withValues(alpha: 0.35),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Row(
            children: [
              Expanded(
                child: Text(
                  '$memberDisplayName paid $memberPct%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.inflow,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  'Others paid $othersPct%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: palette.inflow,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Paid',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: 0.25),
                  shape: BoxShape.circle,
                  border: Border.all(color: palette.accent, width: 1.5),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Fair share',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (statement.peers.isEmpty)
            Text(
              'No member spending recorded yet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkMuted,
              ),
            )
          else
            for (var i = 0; i < statement.peers.length; i++) ...[
              _PeerComparisonRow(
                peer: statement.peers[i],
                statement: statement,
                peopleById: peopleById,
                selfPersonId: selfPersonId,
                forExport: forExport,
                globalMaxMinor: globalMax,
                currency: currency,
                trimZeroDecimals: trimZeroDecimals,
                locale: locale,
              ),
              if (i < statement.peers.length - 1)
                const SizedBox(height: AppSpacing.sm),
            ],
        ],
      ),
    );
  }
}

class _PeerComparisonRow extends StatelessWidget {
  final MemberStatementPeer peer;
  final MemberStatement statement;
  final Map<String, Person> peopleById;
  final String selfPersonId;
  final bool forExport;
  final int globalMaxMinor;
  final String currency;
  final bool trimZeroDecimals;
  final String? locale;

  const _PeerComparisonRow({
    required this.peer,
    required this.statement,
    required this.peopleById,
    required this.selfPersonId,
    required this.forExport,
    required this.globalMaxMinor,
    required this.currency,
    required this.trimZeroDecimals,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final isTarget = peer.isTargetMember;
    final peerDisplayName = _resolvePersonName(
      peer.personId,
      peopleById: peopleById,
      statement: statement,
      forExport: forExport,
      selfPersonId: selfPersonId,
    );

    final paidRatio = globalMaxMinor <= 0
        ? 0.0
        : (peer.paidMinor / globalMaxMinor).clamp(0.0, 1.0);
    final shareRatio = globalMaxMinor <= 0
        ? 0.0
        : (peer.shareMinor / globalMaxMinor).clamp(0.0, 1.0);

    String fmt(int m) => _formatMoney(
          m,
          currency,
          trimZeroDecimals: trimZeroDecimals,
          locale: locale,
        );

    final Color badgeBg;
    final Color badgeFg;
    final String badgeText;
    if (peer.netBalanceMinor > 0) {
      badgeBg = palette.inflowSubtle;
      badgeFg = palette.inflow;
      badgeText = _formatSignedMoney(
        peer.netBalanceMinor,
        currency,
        trimZeroDecimals: trimZeroDecimals,
        locale: locale,
      );
    } else if (peer.netBalanceMinor < 0) {
      badgeBg = palette.outflowSubtle;
      badgeFg = palette.outflow;
      badgeText = _formatSignedMoney(
        peer.netBalanceMinor,
        currency,
        trimZeroDecimals: trimZeroDecimals,
        locale: locale,
      );
    } else {
      badgeBg = palette.surfaceRaised;
      badgeFg = palette.inkMuted;
      badgeText = 'Settled';
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isTarget ? AppSpacing.sm + 2 : AppSpacing.xs + 2,
        vertical: isTarget ? AppSpacing.sm + 2 : AppSpacing.xs + 2,
      ),
      decoration: BoxDecoration(
        color: isTarget ? palette.accentSubtle : Colors.transparent,
        borderRadius: AppRadii.mdBorder,
        border: isTarget
            ? Border.all(
                color: palette.accent.withValues(alpha: 0.45),
                width: 1,
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              PersonAvatar(
                name: peerDisplayName,
                colorKey: peer.avatarColorKey,
                size: 28,
                isSelf: isTarget,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  peerDisplayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: isTarget ? FontWeight.w700 : FontWeight.w500,
                    color: palette.inkPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: AppRadii.pillBorder,
                ),
                child: Text(
                  badgeText,
                  style: AppTypography.amountSmall(palette).copyWith(
                    fontSize: 11.5,
                    color: badgeFg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          _PairedMetricBar(
            label: 'Paid',
            ratio: paidRatio,
            barColor: palette.inflow,
            trackColor: isTarget
                ? palette.surface.withValues(alpha: 0.85)
                : palette.surfaceRaised,
            amountText: fmt(peer.paidMinor),
          ),
          const SizedBox(height: 5),
          _PairedMetricBar(
            label: 'Share',
            ratio: shareRatio,
            barColor: palette.accent,
            trackColor: isTarget
                ? palette.surface.withValues(alpha: 0.85)
                : palette.surfaceRaised,
            amountText: fmt(peer.shareMinor),
          ),
        ],
      ),
    );
  }
}

class _PairedMetricBar extends StatelessWidget {
  final String label;
  final double ratio;
  final Color barColor;
  final Color trackColor;
  final String amountText;

  const _PairedMetricBar({
    required this.label,
    required this.ratio,
    required this.barColor,
    required this.trackColor,
    required this.amountText,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final safeRatio = ratio.isNaN ? 0.0 : ratio.clamp(0.0, 1.0);

    return Row(
      children: [
        SizedBox(
          width: 38,
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.inkMuted,
            ),
          ),
        ),
        Expanded(
          child: Container(
            height: 6,
            decoration: BoxDecoration(
              color: trackColor,
              borderRadius: AppRadii.pillBorder,
            ),
            alignment: Alignment.centerLeft,
            child: safeRatio <= 0
                ? null
                : FractionallySizedBox(
                    widthFactor: safeRatio,
                    child: Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: barColor,
                        borderRadius: AppRadii.pillBorder,
                      ),
                    ),
                  ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: 66,
          child: Text(
            amountText,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.amountSmall(palette).copyWith(
              fontSize: 12,
              color: palette.inkPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryRingDatum {
  final String label;
  final int shareMinor;
  final int expenseCount;
  final Color color;

  const _CategoryRingDatum({
    required this.label,
    required this.shareMinor,
    required this.expenseCount,
    required this.color,
  });
}

/// Breakdown of the member's share by category (donut ring + legend),
/// common vs specific split bar, and excluded-expense reassurance callout.
class MemberShareCompositionCard extends StatelessWidget {
  final MemberStatement statement;
  final bool trimZeroDecimals;
  final String? locale;

  const MemberShareCompositionCard({
    super.key,
    required this.statement,
    this.trimZeroDecimals = true,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final currency = statement.space.currencyCode;

    String fmt(int m) => _formatMoney(
          m,
          currency,
          trimZeroDecimals: trimZeroDecimals,
          locale: locale,
        );

    final activeSlices = [
      for (final slice in statement.categorySlices)
        if (slice.shareMinor > 0) slice,
    ];
    final ringData = <_CategoryRingDatum>[];
    if (activeSlices.length <= 5) {
      for (final slice in activeSlices) {
        ringData.add(
          _CategoryRingDatum(
            label: slice.label,
            shareMinor: slice.shareMinor,
            expenseCount: slice.expenseCount,
            color: palette.tintFor(slice.colorKey).foreground,
          ),
        );
      }
    } else {
      for (var i = 0; i < 5; i++) {
        final slice = activeSlices[i];
        ringData.add(
          _CategoryRingDatum(
            label: slice.label,
            shareMinor: slice.shareMinor,
            expenseCount: slice.expenseCount,
            color: palette.tintFor(slice.colorKey).foreground,
          ),
        );
      }
      var otherMinor = 0;
      var otherCount = 0;
      for (var i = 5; i < activeSlices.length; i++) {
        otherMinor += activeSlices[i].shareMinor;
        otherCount += activeSlices[i].expenseCount;
      }
      ringData.add(
        _CategoryRingDatum(
          label: 'Other',
          shareMinor: otherMinor,
          expenseCount: otherCount,
          color: palette.tintFor('slate').foreground,
        ),
      );
    }

    final totalSliceMinor =
        ringData.fold<int>(0, (sum, d) => sum + d.shareMinor);
    final totalSliceCount =
        ringData.fold<int>(0, (sum, d) => sum + d.expenseCount);

    final splitTotal =
        statement.commonShareMinor + statement.varyingShareMinor;
    final commonRatio = splitTotal <= 0
        ? 0.0
        : (statement.commonShareMinor / splitTotal).clamp(0.0, 1.0);
    final varyingRatio = splitTotal <= 0
        ? 0.0
        : (statement.varyingShareMinor / splitTotal).clamp(0.0, 1.0);

    return _StatementCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Where your share went',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: AppSpacing.md),
          if (ringData.isNotEmpty && totalSliceMinor > 0)
            LayoutBuilder(
              builder: (context, constraints) {
                final ringSize = constraints.maxWidth < 300 ? 104.0 : 120.0;
                const strokeWidth = 16.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: ringSize,
                      height: ringSize,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CustomPaint(
                            size: Size(ringSize, ringSize),
                            painter: _CategoryRingPainter(
                              slices: ringData,
                              totalMinor: totalSliceMinor,
                              trackColor: palette.surfaceRaised,
                              strokeWidth: strokeWidth,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: strokeWidth + 6,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    fmt(statement.memberShareMinor),
                                    maxLines: 1,
                                    style: AppTypography.amountBody(palette)
                                        .copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  totalSliceCount == 1
                                      ? '1 item'
                                      : '$totalSliceCount items',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: palette.inkMuted,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < ringData.length; i++) ...[
                            _CategoryLegendItem(
                              datum: ringData[i],
                              percentText: _formatPercent(
                                ringData[i].shareMinor,
                                totalSliceMinor,
                              ),
                              amountText: fmt(ringData[i].shareMinor),
                            ),
                            if (i < ringData.length - 1)
                              const SizedBox(height: AppSpacing.xs + 2),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            )
          else
            Text(
              'No expense share charged yet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkMuted,
              ),
            ),
          const Divider(height: AppSpacing.xl),
          Text(
            'Common vs specific splits',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: AppRadii.pillBorder,
            child: Container(
              height: 10,
              color: palette.surfaceRaised,
              child: splitTotal <= 0
                  ? null
                  : Row(
                      children: [
                        if (commonRatio > 0)
                          Expanded(
                            flex: math.max(1, (commonRatio * 1000).round()),
                            child: Container(color: palette.accent),
                          ),
                        if (commonRatio > 0 && varyingRatio > 0)
                          const SizedBox(width: 2),
                        if (varyingRatio > 0)
                          Expanded(
                            flex: math.max(1, (varyingRatio * 1000).round()),
                            child: Container(color: palette.planned),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _SplitTypeLegendColumn(
                  dotColor: palette.accent,
                  label: 'Equally shared with group',
                  amountText: fmt(statement.commonShareMinor),
                  percentText: _formatPercent(
                    statement.commonShareMinor,
                    splitTotal,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _SplitTypeLegendColumn(
                  dotColor: palette.planned,
                  label: 'Specific / custom splits',
                  amountText: fmt(statement.varyingShareMinor),
                  percentText: _formatPercent(
                    statement.varyingShareMinor,
                    splitTotal,
                  ),
                ),
              ),
            ],
          ),
          if (statement.excludedExpenseCount > 0) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 2,
                vertical: AppSpacing.sm + 2,
              ),
              decoration: BoxDecoration(
                color: palette.inflowSubtle,
                borderRadius: AppRadii.mdBorder,
                border: Border.all(
                  color: palette.inflow.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.shield_outlined,
                      size: 16,
                      color: palette.inflow,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Not charged for ${statement.excludedExpenseCount} other trip '
                      '${statement.excludedExpenseCount == 1 ? 'expense' : 'expenses'} '
                      '(${fmt(statement.excludedTripTotalMinor)} total)',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.inflow,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CategoryRingPainter extends CustomPainter {
  final List<_CategoryRingDatum> slices;
  final int totalMinor;
  final Color trackColor;
  final double strokeWidth;

  const _CategoryRingPainter({
    required this.slices,
    required this.totalMinor,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;

    final rect = Rect.fromCircle(center: center, radius: radius);
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (totalMinor <= 0 || slices.isEmpty) return;

    const startOffset = -math.pi / 2;
    const fullCircle = math.pi * 2;
    var cursor = 0.0;

    for (final slice in slices) {
      if (slice.shareMinor <= 0) continue;
      final sliceSweep = (slice.shareMinor / totalMinor) * fullCircle;
      final gap = slices.length > 1 ? math.min(0.055, sliceSweep * 0.35) : 0.0;
      final drawSweep = math.max(0.0, sliceSweep - gap);

      if (drawSweep > 0.005) {
        final paint = Paint()
          ..color = slice.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.butt;
        canvas.drawArc(
          rect,
          startOffset + cursor + gap / 2,
          drawSweep,
          false,
          paint,
        );
      }
      cursor += sliceSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _CategoryRingPainter oldDelegate) {
    if (oldDelegate.slices.length != slices.length ||
        oldDelegate.totalMinor != totalMinor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth) {
      return true;
    }
    for (var i = 0; i < slices.length; i++) {
      if (oldDelegate.slices[i].shareMinor != slices[i].shareMinor ||
          oldDelegate.slices[i].color != slices[i].color) {
        return true;
      }
    }
    return false;
  }
}

class _CategoryLegendItem extends StatelessWidget {
  final _CategoryRingDatum datum;
  final String percentText;
  final String amountText;

  const _CategoryLegendItem({
    required this.datum,
    required this.percentText,
    required this.amountText,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: datum.color,
            borderRadius: const BorderRadius.all(Radius.circular(2.5)),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            datum.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.inkPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          percentText,
          style: AppTypography.amountSmall(palette).copyWith(
            fontSize: 11,
            color: palette.inkMuted,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          amountText,
          style: AppTypography.amountSmall(palette).copyWith(
            fontSize: 11.5,
            color: palette.inkPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _SplitTypeLegendColumn extends StatelessWidget {
  final Color dotColor;
  final String label;
  final String amountText;
  final String percentText;

  const _SplitTypeLegendColumn({
    required this.dotColor,
    required this.label,
    required this.amountText,
    required this.percentText,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Text(
            '$amountText · $percentText',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.amountSmall(palette).copyWith(
              fontSize: 12,
              color: palette.inkPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// Compact expense row with an inline proportional bill-slice bar and signed
/// net-impact pill.
class MemberExpenseLedgerItem extends StatelessWidget {
  final MemberStatementExpenseLine line;
  final String currencyCode;
  final Map<String, Person> peopleById;
  final MemberStatement? statement;
  final bool forExport;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final String? locale;
  final VoidCallback? onTap;

  const MemberExpenseLedgerItem({
    super.key,
    required this.line,
    required this.currencyCode,
    this.peopleById = const {},
    this.statement,
    this.forExport = false,
    this.selfPersonId = seed.selfPersonId,
    this.trimZeroDecimals = true,
    this.locale,
    this.onTap,
  });

  String _formatPayers() {
    if (line.paidByPerson.isEmpty) return '—';
    final sorted = line.paidByPerson.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final first = _resolvePersonName(
      sorted.first.key,
      peopleById: peopleById,
      statement: statement,
      forExport: forExport,
      selfPersonId: selfPersonId,
    );
    if (sorted.length == 1) return first;
    if (sorted.length == 2) {
      final second = _resolvePersonName(
        sorted[1].key,
        peopleById: peopleById,
        statement: statement,
        forExport: forExport,
        selfPersonId: selfPersonId,
      );
      return '$first & $second';
    }
    return '$first + ${sorted.length - 1}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    String fmt(int m) => _formatMoney(
          m,
          currencyCode,
          trimZeroDecimals: trimZeroDecimals,
          locale: locale,
        );

    final Color impactBg;
    final Color impactFg;
    final String impactText;
    if (line.netImpactMinor > 0) {
      impactBg = palette.inflowSubtle;
      impactFg = palette.inflow;
      impactText = _formatSignedMoney(
        line.netImpactMinor,
        currencyCode,
        trimZeroDecimals: trimZeroDecimals,
        locale: locale,
      );
    } else if (line.netImpactMinor < 0) {
      impactBg = palette.outflowSubtle;
      impactFg = palette.outflow;
      impactText = _formatSignedMoney(
        line.netImpactMinor,
        currencyCode,
        trimZeroDecimals: trimZeroDecimals,
        locale: locale,
      );
    } else {
      impactBg = palette.surfaceRaised;
      impactFg = palette.inkMuted;
      impactText = 'Even';
    }

    final String barCaption;
    final Color barColor;
    final double barRatio;
    if (line.isIncluded) {
      barCaption =
          'Share ${line.sharePercentRounded}% of ${fmt(line.expenseTotalMinor)}';
      barColor = palette.accent;
      barRatio = line.shareRatio;
    } else if (line.memberPaidAny) {
      barCaption =
          'Paid ${fmt(line.memberPaidMinor)} for others · ${fmt(0)} share';
      barColor = palette.inflow;
      barRatio = line.expenseTotalMinor <= 0
          ? 0.0
          : (line.memberPaidMinor / line.expenseTotalMinor).clamp(0.0, 1.0);
    } else {
      barCaption = 'Excluded · Bill ${fmt(line.expenseTotalMinor)}';
      barColor = palette.inkMuted;
      barRatio = 0.0;
    }

    final chipLabel = line.isCommonEqual
        ? 'Equal'
        : (line.participantCount > 0 ? '${line.participantCount} people' : null);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SpaceBadge(
              iconKey: line.category?.iconKey ?? 'receipt_long',
              colorKey: line.category?.colorKey ?? 'slate',
              size: 36,
              borderRadius: AppRadii.sm,
            ),
            const SizedBox(width: AppSpacing.sm + 2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    line.transaction.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${_formatShortDayMonth(line.transaction.occurredAtMs)} · Paid by ${_formatPayers()}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                      if (chipLabel != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: line.isCommonEqual
                                ? palette.accentSubtle
                                : palette.surfaceRaised,
                            borderRadius: AppRadii.pillBorder,
                          ),
                          child: Text(
                            chipLabel,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              color: line.isCommonEqual
                                  ? palette.accent
                                  : palette.inkSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  fmt(line.memberShareMinor),
                  style: AppTypography.amountBody(palette).copyWith(
                    color: line.isIncluded
                        ? palette.inkPrimary
                        : palette.inkMuted,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: impactBg,
                    borderRadius: AppRadii.pillBorder,
                  ),
                  child: Text(
                    impactText,
                    style: AppTypography.amountSmall(palette).copyWith(
                      fontSize: 11,
                      color: impactFg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          height: 4,
          decoration: BoxDecoration(
            color: palette.surfaceRaised,
            borderRadius: AppRadii.pillBorder,
          ),
          alignment: Alignment.centerLeft,
          child: barRatio <= 0
              ? null
              : FractionallySizedBox(
                  widthFactor: barRatio.clamp(0.0, 1.0),
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: AppRadii.pillBorder,
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 4),
        Text(
          barCaption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.amountSmall(palette).copyWith(
            fontSize: 11.5,
            color: palette.inkMuted,
          ),
        ),
      ],
    );

    if (onTap == null) return content;

    return InkWell(
      onTap: onTap,
      borderRadius: AppRadii.smBorder,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: content,
      ),
    );
  }
}

/// Complete, fixed-width non-scrolling infographic card designed for crisp
/// off-screen PNG capture via [RepaintBoundary].
///
/// Supports optional pagination parameters so very long trips can be split
/// across multiple crisp PNG pages while keeping single-page rendering as the
/// default.
class MemberStatementExportCard extends StatelessWidget {
  final MemberStatement statement;
  final Map<String, Person> peopleById;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final String? locale;
  final double width;
  final bool includeSummarySections;
  final List<MemberStatementExpenseLine>? expenseLinesOverride;
  final bool includeReconciliationAndSettlements;
  final int? pageNumber;
  final int? totalPages;

  const MemberStatementExportCard({
    super.key,
    required this.statement,
    this.peopleById = const {},
    this.selfPersonId = seed.selfPersonId,
    this.trimZeroDecimals = true,
    this.locale,
    this.width = 420,
    this.includeSummarySections = true,
    this.expenseLinesOverride,
    this.includeReconciliationAndSettlements = true,
    this.pageNumber,
    this.totalPages,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final currency = statement.space.currencyCode;
    String fmt(int m) => _formatMoney(
          m,
          currency,
          trimZeroDecimals: trimZeroDecimals,
          locale: locale,
        );
    final diffMinor = statement.memberPaidMinor - statement.memberShareMinor;
    final lines = expenseLinesOverride ?? statement.includedExpenseLines;
    final isMultiPage =
        pageNumber != null && totalPages != null && totalPages! > 1;
    final memberDisplayName = resolveExportPersonName(
      statement.member.id,
      peopleById: peopleById,
      selfPersonId: selfPersonId,
      fallbackPerson: statement.member,
    );
    final showExpensesCard = includeSummarySections ||
        lines.isNotEmpty ||
        includeReconciliationAndSettlements;

    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: width,
        color: palette.canvas,
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Compact brand header
            Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: palette.accentSubtle,
                    borderRadius: const BorderRadius.all(Radius.circular(5)),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.receipt_long_rounded,
                    size: 11,
                    color: palette.accent,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'COLLECTIONS · EXPENSE STATEMENT',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.inkMuted,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      fontSize: 10,
                    ),
                  ),
                ),
                if (isMultiPage) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    'Page $pageNumber of $totalPages',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.inkSecondary,
                      fontWeight: FontWeight.w600,
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            if (includeSummarySections) ...[
              // 2. Hero verdict card (static, frame-1 ready)
              MemberSettlementHeroCard(
                statement: statement,
                peopleById: peopleById,
                selfPersonId: selfPersonId,
                forExport: true,
                trimZeroDecimals: trimZeroDecimals,
                locale: locale,
              ),
              const SizedBox(height: AppSpacing.md),

              // 3. Balance waterfall bridge
              BalanceWaterfallCard(
                statement: statement,
                trimZeroDecimals: trimZeroDecimals,
                locale: locale,
              ),
              const SizedBox(height: AppSpacing.md),

              // 4. Paid vs fair share across members
              TripPaidVsShareCard(
                statement: statement,
                peopleById: peopleById,
                selfPersonId: selfPersonId,
                forExport: true,
                trimZeroDecimals: trimZeroDecimals,
                locale: locale,
              ),
              const SizedBox(height: AppSpacing.md),

              // 5. Category ring + common vs specific + excluded reassurance
              MemberShareCompositionCard(
                statement: statement,
                trimZeroDecimals: trimZeroDecimals,
                locale: locale,
              ),
              const SizedBox(height: AppSpacing.md),
            ] else ...[
              Text(
                "${statement.space.title} · $memberDisplayName's expenses (cont.)",
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: palette.inkPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],

            // 6. Itemized expenses (full list or paginated slice)
            if (showExpensesCard)
              _StatementCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Itemized expenses',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceRaised,
                            borderRadius: AppRadii.pillBorder,
                          ),
                          child: Text(
                            isMultiPage
                                ? '${lines.length} of ${statement.includedExpenseLines.length}'
                                : '${lines.length}',
                            style: AppTypography.amountSmall(palette).copyWith(
                              fontSize: 11.5,
                              color: palette.inkSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    if (lines.isEmpty)
                      Text(
                        'No expenses involving $memberDisplayName yet.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.inkMuted,
                        ),
                      )
                    else ...[
                      for (var i = 0; i < lines.length; i++) ...[
                        MemberExpenseLedgerItem(
                          line: lines[i],
                          currencyCode: currency,
                          peopleById: peopleById,
                          statement: statement,
                          forExport: true,
                          selfPersonId: selfPersonId,
                          trimZeroDecimals: trimZeroDecimals,
                          locale: locale,
                        ),
                        if (i < lines.length - 1)
                          Divider(
                            height: AppSpacing.lg + 4,
                            color: palette.hairline,
                          ),
                      ],
                    ],
                    if (includeReconciliationAndSettlements) ...[
                      const SizedBox(height: AppSpacing.md),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.sm + 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceRaised,
                          borderRadius: AppRadii.mdBorder,
                        ),
                        child: Text(
                          'Total paid ${fmt(statement.memberPaidMinor)} '
                          '$_minusSign Total share ${fmt(statement.memberShareMinor)} '
                          '= ${_formatSignedMoney(diffMinor, currency, trimZeroDecimals: trimZeroDecimals, locale: locale)}',
                          textAlign: TextAlign.center,
                          style: AppTypography.amountSmall(palette).copyWith(
                            fontSize: 12,
                            color: palette.inkPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

            // 7. Recorded settlements (final page only, if present)
            if (includeReconciliationAndSettlements &&
                statement.memberSettlements.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              _StatementCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Recorded settlements',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.sm + 2),
                    for (var i = 0;
                        i < statement.memberSettlements.length;
                        i++) ...[
                      _RecordedSettlementRow(
                        settlement: statement.memberSettlements[i],
                        statement: statement,
                        peopleById: peopleById,
                        forExport: true,
                        selfPersonId: selfPersonId,
                        currency: currency,
                        trimZeroDecimals: trimZeroDecimals,
                        locale: locale,
                      ),
                      if (i < statement.memberSettlements.length - 1)
                        Divider(
                          height: AppSpacing.md + 4,
                          color: palette.hairline,
                        ),
                    ],
                  ],
                ),
              ),
            ],

            // 8. Subtle verified footer
            const SizedBox(height: AppSpacing.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (includeReconciliationAndSettlements) ...[
                  Icon(
                    Icons.verified_outlined,
                    size: 13,
                    color: palette.inkMuted,
                  ),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    includeReconciliationAndSettlements
                        ? (isMultiPage
                            ? 'Generated with Collections · All totals verified · Page $pageNumber of $totalPages'
                            : 'Generated with Collections · All totals verified')
                        : (isMultiPage
                            ? 'Continued on page ${pageNumber! + 1} · Page $pageNumber of $totalPages'
                            : 'Generated with Collections'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.inkMuted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RecordedSettlementRow extends StatelessWidget {
  final Settlement settlement;
  final MemberStatement statement;
  final Map<String, Person> peopleById;
  final bool forExport;
  final String selfPersonId;
  final String currency;
  final bool trimZeroDecimals;
  final String? locale;

  const _RecordedSettlementRow({
    required this.settlement,
    required this.statement,
    required this.peopleById,
    this.forExport = false,
    this.selfPersonId = seed.selfPersonId,
    required this.currency,
    required this.trimZeroDecimals,
    this.locale,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final fromName = _resolvePersonName(
      settlement.fromPersonId,
      peopleById: peopleById,
      statement: statement,
      forExport: forExport,
      selfPersonId: selfPersonId,
    );
    final toName = _resolvePersonName(
      settlement.toPersonId,
      peopleById: peopleById,
      statement: statement,
      forExport: forExport,
      selfPersonId: selfPersonId,
    );
    final isOutgoing = settlement.fromPersonId == statement.member.id;
    final note = settlement.note?.trim() ?? '';
    final meta = [
      _formatShortDayMonth(settlement.settledAtMs),
      settlement.paymentMethod.label,
      if (note.isNotEmpty) note,
    ].join(' · ');

    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: palette.accentSubtle,
            borderRadius: AppRadii.smBorder,
          ),
          alignment: Alignment.center,
          child: Icon(
            isOutgoing ? Icons.north_east_rounded : Icons.south_west_rounded,
            size: 16,
            color: palette.accent,
          ),
        ),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$fromName paid $toName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          _formatMoney(
            settlement.amountMinor,
            currency,
            trimZeroDecimals: trimZeroDecimals,
            locale: locale,
          ),
          style: AppTypography.amountBody(palette).copyWith(
            color: palette.accent,
          ),
        ),
      ],
    );
  }
}
