import 'dart:async';
import 'dart:math' as math;

import 'package:collections/core/database/seed.dart'
    show defaultPersonalSpaceId, selfPersonId;
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

/// Formats a person's cross-space balance as clean, WhatsApp-ready plain text.
///
/// Sign convention matches `SettlementRepository.watchCrossSpaceBalances`:
/// positive means the person owes you; negative means you owe them.
String formatPersonBalanceSummary(
  PersonCrossSpaceBalance entry,
  String currencyCode, {
  bool trimZeroDecimals = true,
  String? selfName,
}) {
  final name = entry.person.name;
  final hasNonZeroBreakdown = entry.breakdown.any((b) => b.netMinor != 0);
  if (entry.isSettled && !hasNonZeroBreakdown) {
    return 'All settled with $name';
  }

  final totals = entry.totalsByCurrencyMinor;
  final lines = <String>[];
  if (totals.isEmpty && hasNonZeroBreakdown) {
    lines.add('Net settled with $name');
  } else {
    for (final totalEntry in totals.entries) {
      final code = totalEntry.key;
      final net = totalEntry.value;
      if (net > 0) {
        lines.add(
          otherOwesSelfLabel(
            selfName,
            name,
            Money(net, code).format(trimZeroDecimals: trimZeroDecimals),
          ),
        );
      } else if (net < 0) {
        lines.add(
          selfOwesOtherLabel(
            selfName,
            name,
            Money(-net, code).format(trimZeroDecimals: trimZeroDecimals),
          ),
        );
      }
    }
  }

  final owesPhrase = isDefaultSelfName(selfName)
      ? 'owes you'
      : 'owes ${selfName!.trim()}';
  final owePhrase = isDefaultSelfName(selfName)
      ? 'you owe'
      : '${selfName!.trim()} owes';
  for (final item in entry.breakdown) {
    if (item.netMinor == 0) continue;
    if (item.netMinor > 0) {
      lines.add(
        '- ${item.spaceTitle}: $owesPhrase ${Money(item.netMinor, item.currencyCode).format(trimZeroDecimals: trimZeroDecimals)}',
      );
    } else {
      lines.add(
        '- ${item.spaceTitle}: $owePhrase ${Money(-item.netMinor, item.currencyCode).format(trimZeroDecimals: trimZeroDecimals)}',
      );
    }
  }

  return lines.join('\n');
}

/// Formats integer minor units as a plain major-unit string for amount inputs.
String _formatMajorInput(int amountMinor, String currencyCode) {
  final absMinor = amountMinor.abs();
  if (absMinor == 0) return '';
  final digits = CurrencyInfo.of(currencyCode).decimalDigits;
  if (digits == 0) return absMinor.toString();
  final scale = _pow10(digits);
  if (absMinor % scale == 0) {
    return (absMinor ~/ scale).toString();
  }
  return (absMinor / scale).toStringAsFixed(digits);
}

int _pow10(int exponent) {
  var result = 1;
  for (var i = 0; i < exponent; i++) {
    result *= 10;
  }
  return result;
}

String _resolveCurrencyCode(PreferencesRepository? prefs) {
  if (prefs != null) return prefs.getDefaultCurrencyCode();
  if (sl.isRegistered<PreferencesRepository>()) {
    return sl<PreferencesRepository>().getDefaultCurrencyCode();
  }
  return 'INR';
}

bool _resolveTrimZeroDecimals(PreferencesRepository? prefs) {
  if (prefs != null) return prefs.getTrimZeroDecimals();
  if (sl.isRegistered<PreferencesRepository>()) {
    return sl<PreferencesRepository>().getTrimZeroDecimals();
  }
  return true;
}

/// Opens a bottom sheet to add or edit a [Person].
Future<Person?> showPersonFormSheet(
  BuildContext context, {
  Person? existing,
  PersonRepository? personRepo,
}) {
  final resolvedRepo = personRepo ?? sl<PersonRepository>();
  return showModalBottomSheet<Person>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PersonFormSheet(
      existing: existing,
      personRepo: resolvedRepo,
    ),
  );
}

/// Opens a bottom sheet to record a full or partial settlement with [person].
Future<bool?> showSettleUpSheet(
  BuildContext context, {
  required Person person,
  required List<PersonSpaceBalance> breakdown,
  String? initialSpaceId,
  SettlementRepository? settlementRepo,
  SpaceRepository? spaceRepo,
  PreferencesRepository? prefs,
  String? selfName,
}) {
  final resolvedSettlementRepo = settlementRepo ?? sl<SettlementRepository>();
  final resolvedSpaceRepo = spaceRepo ?? sl<SpaceRepository>();
  final currencyCode = _resolveCurrencyCode(prefs);
  final trimZeroDecimals = _resolveTrimZeroDecimals(prefs);

  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _SettleUpSheet(
      person: person,
      breakdown: breakdown,
      initialSpaceId: initialSpaceId,
      settlementRepo: resolvedSettlementRepo,
      spaceRepo: resolvedSpaceRepo,
      defaultCurrencyCode: currencyCode,
      trimZeroDecimals: trimZeroDecimals,
      selfName: selfName,
    ),
  );
}

/// Opens a bottom sheet to record a quick 1-on-1 IOU with [person].
Future<bool?> showQuickIouSheet(
  BuildContext context, {
  required Person person,
  String? initialSpaceId,
  TransactionRepository? transactionRepo,
  SpaceRepository? spaceRepo,
  PreferencesRepository? prefs,
  String? selfName,
}) {
  final resolvedTxRepo = transactionRepo ?? sl<TransactionRepository>();
  final resolvedSpaceRepo = spaceRepo ?? sl<SpaceRepository>();
  final currencyCode = _resolveCurrencyCode(prefs);
  final trimZeroDecimals = _resolveTrimZeroDecimals(prefs);

  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _QuickIouSheet(
      person: person,
      initialSpaceId: initialSpaceId,
      transactionRepo: resolvedTxRepo,
      spaceRepo: resolvedSpaceRepo,
      defaultCurrencyCode: currencyCode,
      trimZeroDecimals: trimZeroDecimals,
      selfName: selfName,
    ),
  );
}

// ---------------------------------------------------------------------------
// Person form sheet
// ---------------------------------------------------------------------------

class _PersonFormSheet extends StatefulWidget {
  final Person? existing;
  final PersonRepository personRepo;

  const _PersonFormSheet({
    required this.existing,
    required this.personRepo,
  });

  @override
  State<_PersonFormSheet> createState() => _PersonFormSheetState();
}

class _PersonFormSheetState extends State<_PersonFormSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _upiController;
  late final TextEditingController _noteController;
  final FocusNode _nameFocusNode = FocusNode();
  final FocusNode _phoneFocusNode = FocusNode();
  final FocusNode _upiFocusNode = FocusNode();
  final FocusNode _noteFocusNode = FocusNode();
  bool _didRequestInitialFocus = false;
  late String _selectedColorKey;

  String? _nameError;
  String? _submitError;
  bool _isSaving = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _phoneController = TextEditingController(text: existing?.phone ?? '');
    _upiController = TextEditingController(text: existing?.upiId ?? '');
    _noteController = TextEditingController(text: existing?.note ?? '');
    final existingColor = existing?.avatarColorKey.trim() ?? '';
    _selectedColorKey = SpaceTint.canonicalKeys.contains(existingColor)
        ? existingColor
        : SpaceTint.canonicalKeys.first;

    if (!_isEditing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didRequestInitialFocus) return;
        _didRequestInitialFocus = true;
        _nameFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _upiController.dispose();
    _noteController.dispose();
    _nameFocusNode.dispose();
    _phoneFocusNode.dispose();
    _upiFocusNode.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  String? _nullableTrim(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Enter a name.');
      return;
    }

    setState(() {
      _nameError = null;
      _submitError = null;
      _isSaving = true;
    });

    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final existing = widget.existing;
      final Person saved;
      if (existing == null) {
        final draft = Person(
          id: _uuid.v4(),
          name: name,
          phone: _nullableTrim(_phoneController.text),
          upiId: _nullableTrim(_upiController.text),
          note: _nullableTrim(_noteController.text),
          avatarColorKey: _selectedColorKey,
          sync: SyncMetadata.initial(nowMs: now),
        );
        saved = await widget.personRepo.createPerson(draft);
      } else {
        final draft = existing.copyWith(
          name: name,
          phone: _nullableTrim(_phoneController.text),
          upiId: _nullableTrim(_upiController.text),
          note: _nullableTrim(_noteController.text),
          avatarColorKey: _selectedColorKey,
        );
        saved = await widget.personRepo.updatePerson(draft);
      }

      unawaited(AppHaptics.medium());
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitError = e.message;
        _isSaving = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitError = 'Could not save person. Try again.';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          0,
          AppSpacing.xl,
          AppSpacing.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isEditing ? 'Edit person' : 'Add person',
              style: textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _nameController,
              focusNode: _nameFocusNode,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _phoneFocusNode.requestFocus(),
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. Rohan Sharma',
                errorText: _nameError,
              ),
              onChanged: (_) {
                if (_nameError != null) {
                  setState(() => _nameError = null);
                }
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _phoneController,
              focusNode: _phoneFocusNode,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _upiFocusNode.requestFocus(),
              decoration: const InputDecoration(
                labelText: 'Phone (optional)',
                hintText: '+91 98765 43210',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _upiController,
              focusNode: _upiFocusNode,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _noteFocusNode.requestFocus(),
              decoration: const InputDecoration(
                labelText: 'UPI ID (optional)',
                hintText: 'rohan@upi',
              ),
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
              minLines: 1,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'Flatmate, colleague, etc.',
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Avatar tint',
              style: textTheme.labelMedium?.copyWith(color: palette.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final key in SpaceTint.canonicalKeys)
                  _TintSwatch(
                    tint: palette.tintFor(key),
                    selected: key == _selectedColorKey,
                    onTap: () {
                      AppHaptics.selection();
                      setState(() => _selectedColorKey = key);
                    },
                  ),
              ],
            ),
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.md),
              _InlineErrorBanner(message: _submitError!),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: _isSaving ? null : _submit,
              child: Text(_isEditing ? 'Save changes' : 'Add person'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TintSwatch extends StatelessWidget {
  final SpaceTint tint;
  final bool selected;
  final VoidCallback onTap;

  const _TintSwatch({
    required this.tint,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: tint.key,
      child: TactilePressable(
        onTap: onTap,
        pressedScale: 0.92,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: AnimatedContainer(
              duration: AppMotion.effective(context, AppMotion.fast),
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: tint.subtleFill,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? tint.foreground : Colors.transparent,
                  width: 2,
                ),
              ),
              alignment: Alignment.center,
              child: selected
                  ? Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: tint.foreground,
                    )
                  : Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: tint.foreground,
                        shape: BoxShape.circle,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Settle up sheet
// ---------------------------------------------------------------------------

class _SettleUpSheet extends StatefulWidget {
  final Person person;
  final List<PersonSpaceBalance> breakdown;
  final String? initialSpaceId;
  final SettlementRepository settlementRepo;
  final SpaceRepository spaceRepo;
  final String defaultCurrencyCode;
  final bool trimZeroDecimals;
  final String? selfName;

  const _SettleUpSheet({
    required this.person,
    required this.breakdown,
    required this.initialSpaceId,
    required this.settlementRepo,
    required this.spaceRepo,
    required this.defaultCurrencyCode,
    required this.trimZeroDecimals,
    this.selfName,
  });

  @override
  State<_SettleUpSheet> createState() => _SettleUpSheetState();
}

class _SettleUpSheetState extends State<_SettleUpSheet> {
  late final TextEditingController _amountController;
  late final TextEditingController _noteController;
  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _noteFocusNode = FocusNode();

  StreamSubscription<List<Space>>? _spacesSub;
  List<Space> _allSpaces = const [];
  List<Space> _pickerSpaces = const [];
  bool _spacesLoaded = false;
  String? _selectedSpaceId;
  late bool _personPaidYou;
  PaymentMethod _method = PaymentMethod.upi;
  bool _amountEditedByUser = false;
  bool _isSaving = false;
  String? _amountError;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    final initialSpaceId = _pickInitialSpaceId();
    _selectedSpaceId = initialSpaceId;

    final referenceNet = _netForSpace(initialSpaceId) ?? 0;
    // Positive netMinor means person owes self -> settling means person paid you.
    _personPaidYou = referenceNet >= 0;

    final initialCurrency = _currencyForSpace(initialSpaceId);
    _amountController = TextEditingController(
      text: _formatMajorInput(referenceNet, initialCurrency),
    );
    _noteController = TextEditingController();

    _spacesSub = widget.spaceRepo
        .watchSpaces(includeArchived: true)
        .listen(
      (spaces) {
        if (!mounted) return;
        setState(() {
          final prevCurrency = _activeCurrencyCode;
          _allSpaces = spaces;
          _pickerSpaces = [
            for (final space in spaces)
              if (!space.isLocked &&
                  (!space.isArchived || _hasOpenBalance(space.id)))
                space,
          ];
          _spacesLoaded = true;
          var changedSpace = false;
          final keepExplicitInitial = widget.initialSpaceId != null &&
              widget.initialSpaceId!.isNotEmpty &&
              _selectedSpaceId == widget.initialSpaceId &&
              _allSpaces.any((s) => s.id == _selectedSpaceId);
          if (!keepExplicitInitial &&
              _pickerSpaces.isNotEmpty &&
              !_pickerSpaces.any((s) => s.id == _selectedSpaceId)) {
            _selectedSpaceId = _pickSpaceFromList(_pickerSpaces);
            changedSpace = true;
          }
          final nextCurrency = _activeCurrencyCode;
          if (!_amountEditedByUser &&
              (changedSpace || nextCurrency != prevCurrency)) {
            final spaceNet = _netForSpace(_selectedSpaceId) ?? 0;
            if (spaceNet != 0) {
              _personPaidYou = spaceNet >= 0;
              _amountController.text =
                  _formatMajorInput(spaceNet, nextCurrency);
              _amountError = null;
            } else {
              _amountController.clear();
            }
          }
        });
      },
      onError: (_) {},
    );
  }

  @override
  void dispose() {
    _spacesSub?.cancel();
    _amountController.dispose();
    _noteController.dispose();
    _amountFocusNode.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  bool _hasOpenBalance(String spaceId) {
    for (final item in widget.breakdown) {
      if (item.spaceId == spaceId && item.netMinor != 0) return true;
    }
    return false;
  }

  String _pickInitialSpaceId() {
    if (widget.initialSpaceId != null && widget.initialSpaceId!.isNotEmpty) {
      return widget.initialSpaceId!;
    }
    PersonSpaceBalance? largest;
    for (final item in widget.breakdown) {
      if (item.netMinor == 0) continue;
      if (largest == null || item.netMinor.abs() > largest.netMinor.abs()) {
        largest = item;
      }
    }
    return largest?.spaceId ?? defaultPersonalSpaceId;
  }

  String _pickSpaceFromList(List<Space> spaces) {
    final preferred = _pickInitialSpaceId();
    if (spaces.any((s) => s.id == preferred)) return preferred;
    if (spaces.any((s) => s.id == defaultPersonalSpaceId)) {
      return defaultPersonalSpaceId;
    }
    return spaces.first.id;
  }

  int? _netForSpace(String? spaceId) {
    if (spaceId == null) return null;
    for (final item in widget.breakdown) {
      if (item.spaceId == spaceId) return item.netMinor;
    }
    return null;
  }

  String _currencyForSpace(String? spaceId) {
    if (spaceId != null) {
      for (final space in _allSpaces) {
        if (space.id == spaceId) return space.currencyCode;
      }
      for (final item in widget.breakdown) {
        if (item.spaceId == spaceId) return item.currencyCode;
      }
    }
    return widget.defaultCurrencyCode;
  }

  Space? get _selectedSpace {
    for (final space in _allSpaces) {
      if (space.id == _selectedSpaceId) return space;
    }
    return null;
  }

  String get _activeCurrencyCode =>
      _selectedSpace?.currencyCode ?? _currencyForSpace(_selectedSpaceId);

  void _onSpaceChanged(String? spaceId) {
    if (spaceId == null || spaceId == _selectedSpaceId) return;
    setState(() {
      _selectedSpaceId = spaceId;
      _submitError = null;
      final net = _netForSpace(spaceId);
      if (net != null && net != 0) {
        _personPaidYou = net >= 0;
        if (!_amountEditedByUser) {
          _amountController.text =
              _formatMajorInput(net, _activeCurrencyCode);
          _amountError = null;
        }
      } else if (!_amountEditedByUser) {
        _amountController.clear();
        _amountError = null;
      }
    });
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (widget.person.isSelf || widget.person.id == selfPersonId) {
      setState(
        () => _submitError = 'You cannot record a settlement with yourself.',
      );
      return;
    }
    final spaceId = _selectedSpaceId;
    if (spaceId == null || spaceId.isEmpty) {
      setState(() => _submitError = 'Choose a space for this settlement.');
      return;
    }

    final digits = CurrencyInfo.of(_activeCurrencyCode).decimalDigits;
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
        spaceId: spaceId,
        fromPersonId: _personPaidYou ? widget.person.id : selfPersonId,
        toPersonId: _personPaidYou ? selfPersonId : widget.person.id,
        amountMinor: amountMinor,
        paymentMethod: _method,
        note: noteRaw.isEmpty ? null : noteRaw,
        settledAtMs: now,
        sync: SyncMetadata.initial(nowMs: now),
      );
      await widget.settlementRepo.recordSettlement(settlement);
      unawaited(AppHaptics.medium());
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _submitError =
            'This space is locked. Unlock it or choose another space to settle up.';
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
    final rawInput = _amountController.text;
    final currency = _activeCurrencyCode;
    final digits = CurrencyInfo.of(currency).decimalDigits;
    final previewMinor = ExpressionParser.isExpression(rawInput)
        ? ExpressionParser.evaluateToMinor(rawInput, decimalDigits: digits)
        : null;
    final selectedSpaceNet = _netForSpace(_selectedSpaceId);

    final bottomPadding = math.max(
      viewInsets.bottom,
      MediaQuery.paddingOf(context).bottom,
    );
    final waitingForSpaces =
        widget.initialSpaceId != null && !_spacesLoaded;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          0,
          AppSpacing.xl,
          AppSpacing.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Settle up', style: textTheme.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Record a full or partial payment with ${widget.person.name}.',
              style: textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.lg),
            SlidingSegmentedControl<bool>(
              selected: _personPaidYou,
              onChanged: (value) => setState(() => _personPaidYou = value),
              options: [
                const SegmentOption(
                  value: true,
                  label: 'They paid',
                ),
                SegmentOption(
                  value: false,
                  label: selfPaidLabel(widget.selfName),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _SpaceDropdown(
              spaces: _pickerSpaces,
              selectedSpaceId: _selectedSpaceId,
              onChanged: _onSpaceChanged,
            ),
            if (selectedSpaceNet != null && selectedSpaceNet != 0) ...[
              const SizedBox(height: AppSpacing.xs + 2),
              Text(
                selectedSpaceNet > 0
                    ? '${otherOwesSelfLabel(widget.selfName, widget.person.name, Money(selectedSpaceNet, currency).format(trimZeroDecimals: widget.trimZeroDecimals))} in this space.'
                    : '${selfOwesOtherLabel(widget.selfName, widget.person.name, Money(-selectedSpaceNet, currency).format(trimZeroDecimals: widget.trimZeroDecimals))} in this space.',
                style: textTheme.bodySmall?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _amountController,
              focusNode: _amountFocusNode,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _noteFocusNode.requestFocus(),
              style: AppTypography.amountLarge(palette),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '${CurrencyInfo.of(currency).symbol} ',
                hintText: 'e.g. 500 or 250 + 250',
                errorText: _amountError,
              ),
              onChanged: (_) {
                _amountEditedByUser = true;
                setState(() {
                  _amountError = null;
                  _submitError = null;
                });
              },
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
              style: textTheme.labelMedium?.copyWith(color: palette.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.sm),
            _PaymentMethodChips(
              selected: _method,
              onChanged: (method) {
                AppHaptics.selection();
                setState(() => _method = method);
              },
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
                hintText: 'e.g. Paid via GPay',
              ),
            ),
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.md),
              _InlineErrorBanner(message: _submitError!),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: (_isSaving || waitingForSpaces) ? null : _submit,
              child: _isSaving
                  ? SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.onAccent,
                      ),
                    )
                  : const Text('Record settlement'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Quick IOU sheet
// ---------------------------------------------------------------------------

class _QuickIouSheet extends StatefulWidget {
  final Person person;
  final String? initialSpaceId;
  final TransactionRepository transactionRepo;
  final SpaceRepository spaceRepo;
  final String defaultCurrencyCode;
  final bool trimZeroDecimals;
  final String? selfName;

  const _QuickIouSheet({
    required this.person,
    required this.initialSpaceId,
    required this.transactionRepo,
    required this.spaceRepo,
    required this.defaultCurrencyCode,
    required this.trimZeroDecimals,
    this.selfName,
  });

  @override
  State<_QuickIouSheet> createState() => _QuickIouSheetState();
}

class _QuickIouSheetState extends State<_QuickIouSheet> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _titleFocusNode = FocusNode();
  bool _didRequestInitialFocus = false;

  StreamSubscription<List<Space>>? _spacesSub;
  List<Space> _spaces = const [];
  bool _spacesLoaded = false;
  String? _selectedSpaceId;
  bool _personOwesYou = true;
  PaymentMethod _method = PaymentMethod.upi;
  bool _isSaving = false;
  String? _amountError;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _selectedSpaceId = widget.initialSpaceId ?? defaultPersonalSpaceId;
    _spacesSub = widget.spaceRepo.watchSpaces(includeArchived: false).listen(
      (spaces) {
        if (!mounted) return;
        setState(() {
          _spaces = [
            for (final space in spaces)
              if (!space.isLocked && !space.isArchived) space,
          ];
          _spacesLoaded = true;
          if (_spaces.isNotEmpty &&
              !_spaces.any((s) => s.id == _selectedSpaceId)) {
            final preferred = widget.initialSpaceId ?? defaultPersonalSpaceId;
            if (_spaces.any((s) => s.id == preferred)) {
              _selectedSpaceId = preferred;
            } else if (_spaces.any((s) => s.id == defaultPersonalSpaceId)) {
              _selectedSpaceId = defaultPersonalSpaceId;
            } else {
              _selectedSpaceId = _spaces.first.id;
            }
          }
        });
      },
      onError: (_) {},
    );

    final isSelf = widget.person.isSelf || widget.person.id == selfPersonId;
    if (!isSelf) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didRequestInitialFocus) return;
        _didRequestInitialFocus = true;
        _amountFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _spacesSub?.cancel();
    _amountController.dispose();
    _titleController.dispose();
    _amountFocusNode.dispose();
    _titleFocusNode.dispose();
    super.dispose();
  }

  Space? get _selectedSpace {
    for (final space in _spaces) {
      if (space.id == _selectedSpaceId) return space;
    }
    return null;
  }

  String get _activeCurrencyCode =>
      _selectedSpace?.currencyCode ?? widget.defaultCurrencyCode;

  Future<void> _submit() async {
    if (_isSaving) return;
    if (widget.person.isSelf || widget.person.id == selfPersonId) {
      setState(
        () => _submitError = 'You cannot record an IOU with yourself.',
      );
      return;
    }
    final spaceId = _selectedSpaceId;
    if (spaceId == null || spaceId.isEmpty) {
      setState(() => _submitError = 'Choose a space for this IOU.');
      return;
    }

    final currency = _activeCurrencyCode;
    final digits = CurrencyInfo.of(currency).decimalDigits;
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
      final txId = _uuid.v4();
      final titleRaw = _titleController.text.trim();
      final title = titleRaw.isEmpty ? 'IOU' : titleRaw;
      final sync = SyncMetadata.initial(nowMs: now);

      // If person owes you, you paid the full amount for them.
      // If you owe person, they paid the full amount for you.
      final payerId = _personOwesYou ? selfPersonId : widget.person.id;
      final debtorId = _personOwesYou ? widget.person.id : selfPersonId;

      final transaction = LedgerTransaction(
        id: txId,
        spaceId: spaceId,
        title: title,
        type: TransactionType.iou,
        amountMinor: amountMinor,
        currencyCode: currency,
        paymentMethod: _method,
        splitMode: SplitMode.exact,
        occurredAtMs: now,
        sync: sync,
      );

      final payment = TransactionPayment(
        id: _uuid.v4(),
        transactionId: txId,
        personId: payerId,
        amountMinor: amountMinor,
        sync: sync,
      );

      final split = TransactionSplit(
        id: _uuid.v4(),
        transactionId: txId,
        personId: debtorId,
        shareMinor: amountMinor,
        inputValue: amountMinor,
        sync: sync,
      );

      await widget.transactionRepo.saveTransaction(
        transaction: transaction,
        payments: [payment],
        splits: [split],
      );
      unawaited(AppHaptics.medium());
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _submitError =
            'This space is locked. Unlock it or choose another space.';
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
        _submitError = 'Could not save IOU. Try again.';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final rawInput = _amountController.text;
    final currency = _activeCurrencyCode;
    final digits = CurrencyInfo.of(currency).decimalDigits;
    final previewMinor = ExpressionParser.isExpression(rawInput)
        ? ExpressionParser.evaluateToMinor(rawInput, decimalDigits: digits)
        : null;

    final isSelf = widget.person.isSelf || widget.person.id == selfPersonId;
    final waitingForSpaces =
        widget.initialSpaceId != null && !_spacesLoaded;
    final bottomPadding = math.max(
      viewInsets.bottom,
      MediaQuery.paddingOf(context).bottom,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          0,
          AppSpacing.xl,
          AppSpacing.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Quick IOU', style: textTheme.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Track a direct 1-on-1 balance with ${widget.person.name}.',
              style: textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
            ),
            if (isSelf) ...[
              const SizedBox(height: AppSpacing.md),
              const _InlineErrorBanner(
                message: 'You cannot record an IOU with yourself.',
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            SlidingSegmentedControl<bool>(
              selected: _personOwesYou,
              onChanged: (value) => setState(() => _personOwesYou = value),
              options: [
                SegmentOption(
                  value: true,
                  label: owesSelfLabel(widget.selfName),
                ),
                SegmentOption(
                  value: false,
                  label: selfOweSummaryLabel(widget.selfName),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _SpaceDropdown(
              spaces: _spaces,
              selectedSpaceId: _selectedSpaceId,
              onChanged: (spaceId) => setState(() {
                _selectedSpaceId = spaceId;
                _submitError = null;
              }),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _amountController,
              focusNode: _amountFocusNode,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _titleFocusNode.requestFocus(),
              style: AppTypography.amountLarge(palette),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '${CurrencyInfo.of(currency).symbol} ',
                hintText: 'e.g. 300 or 150 * 2',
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
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _titleController,
              focusNode: _titleFocusNode,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                _titleFocusNode.unfocus();
                FocusManager.instance.primaryFocus?.unfocus();
              },
              decoration: const InputDecoration(
                labelText: 'What for?',
                hintText: 'e.g. Lunch, Cab fare',
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Payment method',
              style: textTheme.labelMedium?.copyWith(color: palette.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.sm),
            _PaymentMethodChips(
              selected: _method,
              onChanged: (method) {
                AppHaptics.selection();
                setState(() => _method = method);
              },
            ),
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.md),
              _InlineErrorBanner(message: _submitError!),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: (_isSaving || isSelf || waitingForSpaces)
                  ? null
                  : _submit,
              child: _isSaving
                  ? SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.onAccent,
                      ),
                    )
                  : const Text('Save IOU'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared sheet controls
// ---------------------------------------------------------------------------

class _SpaceDropdown extends StatelessWidget {
  final List<Space> spaces;
  final String? selectedSpaceId;
  final ValueChanged<String?> onChanged;

  const _SpaceDropdown({
    required this.spaces,
    required this.selectedSpaceId,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final value = spaces.any((s) => s.id == selectedSpaceId)
        ? selectedSpaceId
        : null;

    return DropdownButtonFormField<String>(
      key: ValueKey(value),
      initialValue: value,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Space',
      ),
      items: [
        for (final space in spaces)
          DropdownMenuItem<String>(
            value: space.id,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    space.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (space.isLocked) ...[
                  const SizedBox(width: AppSpacing.xs + 2),
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 14,
                    color: context.palette.inkMuted,
                  ),
                ],
              ],
            ),
          ),
      ],
      onChanged: spaces.isEmpty ? null : onChanged,
    );
  }
}

class _PaymentMethodChips extends StatelessWidget {
  final PaymentMethod selected;
  final ValueChanged<PaymentMethod> onChanged;

  const _PaymentMethodChips({
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final method in PaymentMethod.values)
          ChoiceChip(
            label: Text(method.label),
            selected: method == selected,
            onSelected: (_) => onChanged(method),
          ),
      ],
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
