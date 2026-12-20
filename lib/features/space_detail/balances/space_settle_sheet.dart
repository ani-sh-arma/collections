import 'dart:async';

import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

int _pow10(int exponent) {
  var result = 1;
  for (var i = 0; i < exponent; i++) {
    result *= 10;
  }
  return result;
}

String _formatMajorInput(int? amountMinor, String currencyCode) {
  if (amountMinor == null || amountMinor <= 0) return '';
  final digits = CurrencyInfo.of(currencyCode).decimalDigits;
  if (digits == 0) return amountMinor.toString();
  final scale = _pow10(digits);
  if (amountMinor % scale == 0) {
    return (amountMinor ~/ scale).toString();
  }
  return (amountMinor / scale).toStringAsFixed(digits);
}

/// Opens a modal bottom sheet to record a full or partial settlement between
/// any two members of [space].
///
/// Returns the saved [Settlement] on success, or `null` if cancelled or if
/// [space] is locked.
Future<Settlement?> showSpaceSettleSheet(
  BuildContext context, {
  required Space space,
  required Person fromPerson,
  required Person toPerson,
  int? suggestedAmountMinor,
  required SettlementRepository settlementRepo,
  bool trimZeroDecimals = true,
}) {
  if (space.isLocked) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Unlock this space to record settlements.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return Future.value(null);
  }

  return showModalBottomSheet<Settlement>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _SpaceSettleSheet(
      space: space,
      fromPerson: fromPerson,
      toPerson: toPerson,
      suggestedAmountMinor: suggestedAmountMinor,
      settlementRepo: settlementRepo,
      trimZeroDecimals: trimZeroDecimals,
    ),
  );
}

class _SpaceSettleSheet extends StatefulWidget {
  final Space space;
  final Person fromPerson;
  final Person toPerson;
  final int? suggestedAmountMinor;
  final SettlementRepository settlementRepo;
  final bool trimZeroDecimals;

  const _SpaceSettleSheet({
    required this.space,
    required this.fromPerson,
    required this.toPerson,
    required this.suggestedAmountMinor,
    required this.settlementRepo,
    required this.trimZeroDecimals,
  });

  @override
  State<_SpaceSettleSheet> createState() => _SpaceSettleSheetState();
}

class _SpaceSettleSheetState extends State<_SpaceSettleSheet> {
  late final TextEditingController _amountController;
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _noteFocusNode = FocusNode();

  PaymentMethod _method = PaymentMethod.upi;
  bool _isSaving = false;
  bool _copiedUpi = false;
  Timer? _copyResetTimer;
  String? _amountError;
  String? _submitError;

  String get _currencyCode => widget.space.currencyCode;

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(
      text: _formatMajorInput(widget.suggestedAmountMinor, _currencyCode),
    );
  }

  @override
  void dispose() {
    _copyResetTimer?.cancel();
    _amountController.dispose();
    _noteController.dispose();
    _amountFocusNode.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  Future<void> _copyUpi(String upiId) async {
    await Clipboard.setData(ClipboardData(text: upiId));
    unawaited(AppHaptics.selection());
    if (!mounted) return;
    _copyResetTimer?.cancel();
    setState(() => _copiedUpi = true);
    _copyResetTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() => _copiedUpi = false);
    });
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (widget.space.isLocked) {
      setState(() {
        _submitError = 'This space is locked. Unlock it to record settlements.';
      });
      return;
    }

    final digits = CurrencyInfo.of(_currencyCode).decimalDigits;
    final amountMinor = ExpressionParser.evaluateToMinor(
      _amountController.text,
      decimalDigits: digits,
    );
    if (amountMinor == null || amountMinor <= 0) {
      setState(() => _amountError = 'Enter an amount greater than zero.');
      return;
    }

    setState(() {
      _amountError = null;
      _submitError = null;
      _isSaving = true;
    });

    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final noteRaw = _noteController.text.trim();
      final settlement = Settlement(
        id: _uuid.v4(),
        spaceId: widget.space.id,
        fromPersonId: widget.fromPerson.id,
        toPersonId: widget.toPerson.id,
        amountMinor: amountMinor,
        paymentMethod: _method,
        note: noteRaw.isEmpty ? null : noteRaw,
        settledAtMs: now,
        sync: SyncMetadata.initial(nowMs: now),
      );
      final saved = await widget.settlementRepo.recordSettlement(settlement);
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _submitError = 'This space is locked. Unlock it to record settlements.';
        _isSaving = false;
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitError = e.message;
        _isSaving = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitError = 'Could not record settlement. Try again.';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final currency = _currencyCode;
    final currencyInfo = CurrencyInfo.of(currency);
    final rawInput = _amountController.text;
    final previewMinor = ExpressionParser.isExpression(rawInput)
        ? ExpressionParser.evaluateToMinor(
            rawInput,
            decimalDigits: currencyInfo.decimalDigits,
          )
        : null;
    final upiId = widget.toPerson.upiId?.trim() ?? '';

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.sm,
            AppSpacing.xl,
            AppSpacing.xxl,
          ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Record settlement', style: textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.md,
              ),
              decoration: BoxDecoration(
                color: palette.surfaceRaised,
                borderRadius: AppRadii.mdBorder,
                border: Border.all(color: palette.hairline, width: 1),
              ),
              child: Row(
                children: [
                  PersonAvatar(
                    name: widget.fromPerson.name,
                    colorKey: widget.fromPerson.avatarColorKey,
                    isSelf: widget.fromPerson.isSelf,
                    size: 32,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: palette.inkSecondary,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  PersonAvatar(
                    name: widget.toPerson.name,
                    colorKey: widget.toPerson.avatarColorKey,
                    isSelf: widget.toPerson.isSelf,
                    size: 32,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      '${widget.fromPerson.name} pays ${widget.toPerson.name}',
                      style: textTheme.titleSmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            if (upiId.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  button: true,
                  label: _copiedUpi ? 'Copied UPI ID' : 'Copy UPI ID',
                  child: TactilePressable(
                    onTap: () => unawaited(_copyUpi(upiId)),
                    borderRadius: AppRadii.pillBorder,
                    child: AnimatedContainer(
                      duration: AppMotion.effective(context, AppMotion.fast),
                      curve: AppMotion.easeOut,
                      constraints: const BoxConstraints(minHeight: 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                      decoration: BoxDecoration(
                        color: _copiedUpi
                            ? palette.inflowSubtle
                            : palette.accentSubtle,
                        borderRadius: AppRadii.pillBorder,
                        border: Border.all(
                          color: (_copiedUpi ? palette.inflow : palette.accent)
                              .withValues(alpha: 0.35),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _copiedUpi
                                ? Icons.check_rounded
                                : Icons.copy_rounded,
                            size: 14,
                            color: _copiedUpi ? palette.inflow : palette.accent,
                          ),
                          const SizedBox(width: AppSpacing.xs + 2),
                          Flexible(
                            child: Text(
                              _copiedUpi ? 'Copied UPI ID' : 'UPI: $upiId',
                              style: textTheme.labelMedium?.copyWith(
                                color:
                                    _copiedUpi ? palette.inflow : palette.accent,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _amountController,
              focusNode: _amountFocusNode,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _noteFocusNode.requestFocus(),
              style: AppTypography.amountLarge(palette),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '${currencyInfo.symbol} ',
                hintText: currencyInfo.decimalDigits == 0
                    ? 'e.g. 1000 or 500 + 500'
                    : 'e.g. 500 or 250 + 250',
                errorText: _amountError,
              ),
              onChanged: (_) => setState(() {
                _amountError = null;
                _submitError = null;
              }),
            ),
            if (previewMinor != null && previewMinor > 0) ...[
              const SizedBox(height: AppSpacing.xs + 2),
              Text(
                '= ${Money(previewMinor, currency).format(trimZeroDecimals: widget.trimZeroDecimals)}',
                style: AppTypography.amountSmall(palette).copyWith(
                  color: palette.accent,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Payment method',
              style: textTheme.labelMedium?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final method in PaymentMethod.values)
                  ChoiceChip(
                    label: Text(method.label),
                    selected: method == _method,
                    onSelected: (_) {
                      AppHaptics.selection();
                      setState(() => _method = method);
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _noteController,
              focusNode: _noteFocusNode,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                _noteFocusNode.unfocus();
                FocusManager.instance.primaryFocus?.unfocus();
              },
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'Paid via GPay',
              ),
            ),
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.md),
              _InlineErrorBanner(message: _submitError!),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: (_isSaving || widget.space.isLocked) ? null : _submit,
              child: _isSaving
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.inkMuted,
                      ),
                    )
                  : const Text('Mark settled'),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  final String message;

  const _InlineErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: palette.outflowSubtle,
        borderRadius: AppRadii.smBorder,
        border: Border.all(
          color: palette.outflow.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: palette.outflow,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(color: palette.outflow),
            ),
          ),
        ],
      ),
    );
  }
}
