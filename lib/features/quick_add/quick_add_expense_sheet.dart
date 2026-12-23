import 'dart:async';

import 'package:collections/core/database/seed.dart'
    show defaultPersonalSpaceId, selfPersonId;
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

const List<SplitMode> _editableSplitModes = [
  SplitMode.equal,
  SplitMode.exact,
  SplitMode.percent,
  SplitMode.shares,
  SplitMode.adjustment,
];

/// Opens the Quick Add / Edit transaction modal bottom sheet.
///
/// Returns `true` when a transaction was saved, or `false`/`null` if dismissed.
Future<bool?> showQuickAddExpenseSheet(
  BuildContext context, {
  String? initialSpaceId,
  TransactionWithDetails? existing,
  TransactionType? initialType,
  String? initialPlanItemId,
  String? initialPlanItemTitle,
  String? initialTitle,
  int? initialAmountMinor,
  String? initialCurrencyCode,
  String? initialCategoryId,
  String? initialNote,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => QuickAddExpenseSheet(
      initialSpaceId: initialSpaceId,
      existing: existing,
      initialType: initialType,
      initialPlanItemId: initialPlanItemId,
      initialPlanItemTitle: initialPlanItemTitle,
      initialTitle: initialTitle,
      initialAmountMinor: initialAmountMinor,
      initialCurrencyCode: initialCurrencyCode,
      initialCategoryId: initialCategoryId,
      initialNote: initialNote,
    ),
  );
}

/// Modal bottom sheet for creating and editing expenses, income, pool entries,
/// and IOUs with inline math expressions, multi-payer support, and all 5 split
/// modes.
class QuickAddExpenseSheet extends StatefulWidget {
  final String? initialSpaceId;
  final TransactionWithDetails? existing;
  final TransactionType? initialType;
  final String? initialPlanItemId;
  final String? initialPlanItemTitle;
  final String? initialTitle;
  final int? initialAmountMinor;
  final String? initialCurrencyCode;
  final String? initialCategoryId;
  final String? initialNote;

  final SpaceRepository? spaceRepository;
  final PersonRepository? personRepository;
  final CategoryRepository? categoryRepository;
  final TransactionRepository? transactionRepository;
  final PreferencesRepository? preferencesRepository;

  const QuickAddExpenseSheet({
    super.key,
    this.initialSpaceId,
    this.existing,
    this.initialType,
    this.initialPlanItemId,
    this.initialPlanItemTitle,
    this.initialTitle,
    this.initialAmountMinor,
    this.initialCurrencyCode,
    this.initialCategoryId,
    this.initialNote,
    this.spaceRepository,
    this.personRepository,
    this.categoryRepository,
    this.transactionRepository,
    this.preferencesRepository,
  });

  @override
  State<QuickAddExpenseSheet> createState() => _QuickAddExpenseSheetState();
}

class _QuickAddExpenseSheetState extends State<QuickAddExpenseSheet> {
  static const _uuid = Uuid();

  late final SpaceRepository _spaceRepo;
  late final PersonRepository _personRepo;
  late final CategoryRepository _categoryRepo;
  late final TransactionRepository _txRepo;
  late final PreferencesRepository _prefsRepo;

  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _titleFocusNode = FocusNode();
  final FocusNode _noteFocusNode = FocusNode();
  bool _didRequestInitialFocus = false;

  final Map<String, TextEditingController> _splitControllers = {};
  final Map<String, TextEditingController> _payerControllers = {};

  StreamSubscription<List<Space>>? _spacesSub;
  StreamSubscription<List<Person>>? _membersSub;
  StreamSubscription<List<Person>>? _peopleSub;
  StreamSubscription<List<Category>>? _categoriesSub;

  List<Space> _unlockedSpaces = const [];
  List<Person> _activeMembers = const [];
  List<Person> _members = const [];
  final Map<String, Person> _allPeopleById = {};
  final Set<String> _historicalParticipantIds = <String>{};
  final Set<String> _historicalOnlyMemberIds = <String>{};
  bool _didReceiveActiveMembers = false;
  bool _didReceivePeople = false;

  List<Category> _categories = const [];
  Space? _lockedExistingSpace;
  bool _didLoadExistingSpace = false;
  bool _preserveUnsplitOnEdit = false;
  String? _prefilledAmountCurrencyCode;
  String? _prefilledAmountText;

  String? _selectedSpaceId;
  String? _selectedCategoryId;
  late TransactionType _type;
  late PaymentMethod _paymentMethod;
  late int _occurredAtMs;
  late SplitMode _splitMode;

  bool _showNoteField = false;
  bool _isMultiPayer = false;
  String? _singlePayerId;
  final Set<String> _includedMemberIds = <String>{};
  bool _didSeedInitialMembers = false;
  bool _didRestoreExistingSplit = false;

  bool _isSaving = false;
  String? _errorMessage;

  bool get _isEditing => widget.existing != null;

  Space? get _selectedSpace {
    final targetId = _selectedSpaceId;
    if (targetId != null) {
      for (final space in _unlockedSpaces) {
        if (space.id == targetId) return space;
      }
      if (_lockedExistingSpace != null && _lockedExistingSpace!.id == targetId) {
        return _lockedExistingSpace;
      }
    }
    return _unlockedSpaces.isNotEmpty ? _unlockedSpaces.first : _lockedExistingSpace;
  }

  String get _currencyCode =>
      _selectedSpace?.currencyCode ??
      widget.existing?.transaction.currencyCode ??
      _prefsRepo.getDefaultCurrencyCode();

  CurrencyInfo get _currencyInfo => CurrencyInfo.of(_currencyCode);

  bool get _isPoolType =>
      _type == TransactionType.poolIn || _type == TransactionType.poolOut;

  bool get _shouldShowTypeToggle {
    if (_isEditing) return false;
    final space = _selectedSpace;
    if (space == null || space.kind != SpaceKind.personal) return false;
    return widget.initialType == null ||
        widget.initialType == TransactionType.expense ||
        widget.initialType == TransactionType.income;
  }

  bool get _shouldShowPoolTypeToggle {
    if (_isEditing) return false;
    final space = _selectedSpace;
    if (space == null || space.kind == SpaceKind.personal) return false;
    return widget.initialType == TransactionType.poolIn ||
        widget.initialType == TransactionType.poolOut;
  }

  bool get _shouldShowPoolPayerPicker => _isPoolType && _members.length > 1;

  bool get _shouldShowSplitSection {
    if (_preserveUnsplitOnEdit) return false;
    final space = _selectedSpace;
    if (space == null) return false;
    final supportsSplit = _members.length > 1 ||
        space.enabledModules.contains(SpaceModule.balances) ||
        (_isEditing && widget.existing!.transaction.splitMode != SplitMode.none);
    final splitTypeAllowed =
        _type == TransactionType.expense || _type == TransactionType.iou;
    return supportsSplit && splitTypeAllowed;
  }

  SplitMode get _effectiveSplitMode =>
      _shouldShowSplitSection ? _splitMode : SplitMode.none;

  String get _headerTitle {
    if (_isEditing) return 'Edit entry';
    return switch (_type) {
      TransactionType.income => 'Add income',
      TransactionType.poolIn => 'Add pool fund',
      TransactionType.poolOut => 'Add pool expense',
      _ => 'Add expense',
    };
  }

  String get _submitLabel {
    if (_isEditing) return 'Save changes';
    return switch (_type) {
      TransactionType.income => 'Add income',
      TransactionType.poolIn => 'Add to pool',
      TransactionType.poolOut => 'Spend from pool',
      _ => 'Add expense',
    };
  }

  @override
  void initState() {
    super.initState();
    _spaceRepo = widget.spaceRepository ?? sl<SpaceRepository>();
    _personRepo = widget.personRepository ?? sl<PersonRepository>();
    _categoryRepo = widget.categoryRepository ?? sl<CategoryRepository>();
    _txRepo = widget.transactionRepository ?? sl<TransactionRepository>();
    _prefsRepo = widget.preferencesRepository ?? sl<PreferencesRepository>();

    final existingTx = widget.existing?.transaction;
    if (existingTx != null) {
      _type = existingTx.type;
      _paymentMethod = existingTx.paymentMethod;
      _occurredAtMs = existingTx.occurredAtMs;
      _selectedSpaceId = existingTx.spaceId;
      _selectedCategoryId = existingTx.categoryId;
      _preserveUnsplitOnEdit = existingTx.splitMode == SplitMode.none;
      _splitMode = existingTx.splitMode == SplitMode.none
          ? SplitMode.equal
          : existingTx.splitMode;
      _titleController.text = existingTx.title;
      final note = existingTx.note ?? '';
      _noteController.text = note;
      _showNoteField = note.isNotEmpty;
      final info = CurrencyInfo.of(existingTx.currencyCode);
      _amountController.text = _formatMajorInput(
        existingTx.amountMinor,
        info.decimalDigits,
      );
      if (widget.existing!.payments.length > 1) {
        _isMultiPayer = true;
      } else if (widget.existing!.payments.length == 1) {
        _singlePayerId = widget.existing!.payments.first.personId;
      }
      for (final payment in widget.existing!.payments) {
        _historicalParticipantIds.add(payment.personId);
      }
      for (final split in widget.existing!.splits) {
        _historicalParticipantIds.add(split.personId);
      }
    } else {
      _type = widget.initialType ?? TransactionType.expense;
      _paymentMethod = PaymentMethod.upi;
      _occurredAtMs = DateTime.now().millisecondsSinceEpoch;
      _selectedSpaceId = widget.initialSpaceId ??
          _prefsRepo.getLastUsedSpaceId() ??
          defaultPersonalSpaceId;
      _selectedCategoryId = widget.initialCategoryId;
      _splitMode = SplitMode.equal;
      if (widget.initialTitle != null && widget.initialTitle!.isNotEmpty) {
        _titleController.text = widget.initialTitle!;
      }
      final note = widget.initialNote ?? '';
      _noteController.text = note;
      _showNoteField = note.isNotEmpty;
      final initialMinor = widget.initialAmountMinor;
      if (initialMinor != null && initialMinor > 0) {
        final rawInitialCurrency = widget.initialCurrencyCode?.trim();
        final code = (rawInitialCurrency != null && rawInitialCurrency.isNotEmpty)
            ? rawInitialCurrency.toUpperCase()
            : _prefsRepo.getDefaultCurrencyCode();
        final info = CurrencyInfo.of(code);
        final formatted = _formatMajorInput(initialMinor, info.decimalDigits);
        _amountController.text = formatted;
        _prefilledAmountCurrencyCode = code;
        _prefilledAmountText = formatted;
      }
    }

    _amountController.addListener(_handleFieldChanged);
    _titleController.addListener(_handleFieldChanged);

    _spacesSub = _spaceRepo.watchSpaces(includeArchived: false).listen(
      _onSpacesUpdated,
      onError: _onStreamError,
    );

    if (existingTx != null) {
      _loadExistingSpaceFallback(existingTx.spaceId);
      if (_historicalParticipantIds.isNotEmpty) {
        _peopleSub = _personRepo.watchPeople().listen(
          _onPeopleUpdated,
          onError: _onStreamError,
        );
      }
    }

    _subscribeCategories();
    if (_selectedSpaceId != null) {
      _subscribeMembers(_selectedSpaceId!);
    }
    _ensureSelfFallbackIfNeeded();

    if (!_isEditing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didRequestInitialFocus) return;
        _didRequestInitialFocus = true;
        _amountFocusNode.requestFocus();
      });
    }
  }

  Future<void> _loadExistingSpaceFallback(String spaceId) async {
    try {
      final space = await _spaceRepo.getSpaceById(spaceId);
      if (!mounted) return;
      setState(() {
        _didLoadExistingSpace = true;
        if (space != null && (space.isLocked || space.isArchived)) {
          _lockedExistingSpace = space;
          _selectedSpaceId = space.id;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _didLoadExistingSpace = true);
      }
    }
  }

  Future<void> _ensureSelfFallbackIfNeeded() async {
    // Keeps personRepo referenced for consistency and future lookup if needed.
    try {
      await _personRepo.getSelf();
    } catch (_) {
      // Ignore if test/seed hasn't initialized yet.
    }
  }

  @override
  void dispose() {
    _spacesSub?.cancel();
    _membersSub?.cancel();
    _peopleSub?.cancel();
    _categoriesSub?.cancel();
    _amountController.removeListener(_handleFieldChanged);
    _titleController.removeListener(_handleFieldChanged);
    _amountController.dispose();
    _titleController.dispose();
    _noteController.dispose();
    _amountFocusNode.dispose();
    _titleFocusNode.dispose();
    _noteFocusNode.dispose();
    for (final controller in _splitControllers.values) {
      controller.dispose();
    }
    for (final controller in _payerControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _handleFieldChanged() {
    if (!mounted) return;
    setState(() {
      if (_errorMessage != null) {
        _errorMessage = null;
      }
    });
  }

  void _onStreamError(Object error) {
    if (!mounted) return;
    setState(() => _errorMessage = error.toString());
  }

  void _onSpacesUpdated(List<Space> spaces) {
    if (!mounted) return;
    final unlocked =
        spaces.where((s) => !s.isLocked && !s.isArchived).toList();
    String? nextSpaceId = _selectedSpaceId;

    final matchesUnlocked =
        nextSpaceId != null && unlocked.any((s) => s.id == nextSpaceId);
    final matchesLockedExisting =
        nextSpaceId != null && _lockedExistingSpace?.id == nextSpaceId;

    if (!matchesUnlocked &&
        !matchesLockedExisting &&
        !(_isEditing && !_didLoadExistingSpace)) {
      if (_isEditing && nextSpaceId != null) {
        // Space may have been locked or archived while editing; keep it pinned
        // and reload its latest state instead of silently switching spaces.
        unawaited(_loadExistingSpaceFallback(nextSpaceId));
      } else if (unlocked.any((s) => s.id == defaultPersonalSpaceId)) {
        nextSpaceId = defaultPersonalSpaceId;
      } else if (unlocked.isNotEmpty) {
        nextSpaceId = unlocked.first.id;
      }
    }

    final changedSpace = nextSpaceId != _selectedSpaceId;
    Space? resolvedSpace;
    if (nextSpaceId != null) {
      for (final space in unlocked) {
        if (space.id == nextSpaceId) {
          resolvedSpace = space;
          break;
        }
      }
      if (resolvedSpace == null && _lockedExistingSpace?.id == nextSpaceId) {
        resolvedSpace = _lockedExistingSpace;
      }
    } else if (unlocked.isNotEmpty) {
      resolvedSpace = unlocked.first;
    }

    if (!_isEditing &&
        widget.initialCurrencyCode == null &&
        resolvedSpace != null &&
        _prefilledAmountCurrencyCode != null &&
        widget.initialAmountMinor != null &&
        widget.initialAmountMinor! > 0 &&
        resolvedSpace.currencyCode != _prefilledAmountCurrencyCode &&
        _amountController.text == _prefilledAmountText) {
      final info = CurrencyInfo.of(resolvedSpace.currencyCode);
      final formatted = _formatMajorInput(
        widget.initialAmountMinor!,
        info.decimalDigits,
      );
      _prefilledAmountCurrencyCode = resolvedSpace.currencyCode;
      _prefilledAmountText = formatted;
      _amountController.text = formatted;
    }

    setState(() {
      _unlockedSpaces = unlocked;
      _selectedSpaceId = nextSpaceId;
    });

    if (changedSpace && nextSpaceId != null) {
      _didSeedInitialMembers = false;
      _didReceiveActiveMembers = false;
      _subscribeMembers(nextSpaceId);
    }
  }

  void _subscribeMembers(String spaceId) {
    _membersSub?.cancel();
    _membersSub = _spaceRepo.watchSpaceMembers(spaceId).listen(
      (members) {
        if (!mounted) return;
        _activeMembers = members;
        _didReceiveActiveMembers = true;
        _recomputeMergedMembers();
      },
      onError: _onStreamError,
    );
  }

  void _onPeopleUpdated(List<Person> people) {
    if (!mounted) return;
    _allPeopleById
      ..clear()
      ..addEntries(people.map((p) => MapEntry(p.id, p)));
    _didReceivePeople = true;
    _recomputeMergedMembers();
  }

  void _recomputeMergedMembers() {
    if (!mounted) return;
    final includeHistorical = _isEditing &&
        _selectedSpaceId == widget.existing!.transaction.spaceId &&
        _historicalParticipantIds.isNotEmpty;

    final activeIds = _activeMembers.map((m) => m.id).toSet();
    final hasMissingHistorical = includeHistorical &&
        _historicalParticipantIds.any((id) => !activeIds.contains(id));

    // Wait for watchPeople() before restoring an edited transaction that has
    // participants missing from space_members so we don't drop them early.
    final canRestore =
        _didReceiveActiveMembers && (!hasMissingHistorical || _didReceivePeople);

    final merged = List<Person>.of(_activeMembers);
    final historicalOnlyIds = <String>{};

    if (includeHistorical) {
      final historicalMembers = <Person>[];
      for (final id in _historicalParticipantIds) {
        if (activeIds.contains(id)) continue;
        final known = _allPeopleById[id];
        if (known != null) {
          historicalMembers.add(known);
          historicalOnlyIds.add(id);
        } else if (_didReceivePeople) {
          historicalMembers.add(
            Person(
              id: id,
              name: 'Former member',
              isSelf: id == selfPersonId,
              sync: SyncMetadata.initial(
                nowMs: widget.existing!.transaction.occurredAtMs,
              ),
            ),
          );
          historicalOnlyIds.add(id);
        }
      }
      historicalMembers.sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
      merged.addAll(historicalMembers);
    }

    _historicalOnlyMemberIds
      ..clear()
      ..addAll(historicalOnlyIds);
    _onMembersUpdated(merged, allowRestoreExisting: canRestore);
  }

  void _onMembersUpdated(
    List<Person> members, {
    required bool allowRestoreExisting,
  }) {
    if (!mounted) return;
    final memberIds = members.map((m) => m.id).toSet();

    for (final member in members) {
      _splitControllers.putIfAbsent(member.id, () {
        final controller = TextEditingController();
        controller.addListener(_handleFieldChanged);
        return controller;
      });
      _payerControllers.putIfAbsent(member.id, () {
        final controller = TextEditingController();
        controller.addListener(_handleFieldChanged);
        return controller;
      });
    }

    // Dispose controllers for members that are no longer in this space.
    final removedSplitIds =
        _splitControllers.keys.where((id) => !memberIds.contains(id)).toList();
    for (final id in removedSplitIds) {
      final controller = _splitControllers.remove(id);
      controller?.removeListener(_handleFieldChanged);
      controller?.dispose();
    }
    final removedPayerIds =
        _payerControllers.keys.where((id) => !memberIds.contains(id)).toList();
    for (final id in removedPayerIds) {
      final controller = _payerControllers.remove(id);
      controller?.removeListener(_handleFieldChanged);
      controller?.dispose();
    }

    _includedMemberIds.removeWhere((id) => !memberIds.contains(id));

    if (_isEditing &&
        !_didRestoreExistingSplit &&
        allowRestoreExisting &&
        members.isNotEmpty &&
        _selectedSpaceId == widget.existing!.transaction.spaceId) {
      _restoreExistingSplitAndPayments(members);
      _didRestoreExistingSplit = true;
      _didSeedInitialMembers = true;
    } else if (!_didSeedInitialMembers && members.isNotEmpty) {
      _includedMemberIds
        ..clear()
        ..addAll(memberIds);
      _didSeedInitialMembers = true;
    }

    if (_singlePayerId == null || !memberIds.contains(_singlePayerId)) {
      Person? selfMember;
      for (final m in members) {
        if (m.isSelf || m.id == selfPersonId) {
          selfMember = m;
          break;
        }
      }
      _singlePayerId =
          selfMember?.id ?? (members.isNotEmpty ? members.first.id : null);
    }

    setState(() {
      _members = members;
    });
  }

  void _restoreExistingSplitAndPayments(List<Person> members) {
    final existing = widget.existing;
    if (existing == null) return;
    final memberIds = members.map((m) => m.id).toSet();
    final decimalDigits = CurrencyInfo.of(existing.transaction.currencyCode).decimalDigits;

    if (existing.payments.length > 1) {
      _isMultiPayer = true;
      for (final payment in existing.payments) {
        final controller = _payerControllers[payment.personId];
        if (controller != null) {
          controller.text =
              _formatMajorInput(payment.amountMinor, decimalDigits);
        }
      }
    } else if (existing.payments.length == 1 &&
        memberIds.contains(existing.payments.first.personId)) {
      _isMultiPayer = false;
      _singlePayerId = existing.payments.first.personId;
    }

    if (existing.splits.isEmpty) {
      _includedMemberIds
        ..clear()
        ..addAll(memberIds);
      return;
    }

    final splitMode = existing.transaction.splitMode;
    if (splitMode != SplitMode.none) {
      _splitMode = splitMode;
    }
    _includedMemberIds.clear();
    for (final split in existing.splits) {
      if (!memberIds.contains(split.personId)) continue;
      _includedMemberIds.add(split.personId);
      final controller = _splitControllers[split.personId];
      if (controller == null) continue;

      switch (splitMode) {
        case SplitMode.none:
        case SplitMode.equal:
          break;
        case SplitMode.exact:
          final minor = split.inputValue ?? split.shareMinor;
          controller.text = _formatMajorInput(minor, decimalDigits);
        case SplitMode.percent:
          final bps = split.inputValue ?? 0;
          controller.text = _formatPercentNumber(bps);
        case SplitMode.shares:
          final shares = split.inputValue ?? 0;
          controller.text = shares == 0 ? '' : shares.toString();
        case SplitMode.adjustment:
          final adjMinor = split.inputValue ?? 0;
          controller.text =
              adjMinor == 0 ? '' : _formatMajorInput(adjMinor, decimalDigits);
      }
    }

    if (_includedMemberIds.isEmpty) {
      _includedMemberIds.addAll(memberIds);
    }
  }

  void _subscribeCategories() {
    _categoriesSub?.cancel();
    final kind = _type == TransactionType.income
        ? CategoryKind.income
        : CategoryKind.expense;
    _categoriesSub = _categoryRepo.watchCategories(kind: kind).listen(
      (categories) {
        if (!mounted) return;
        setState(() {
          _categories = categories;
          if (_selectedCategoryId != null &&
              !categories.any((c) => c.id == _selectedCategoryId)) {
            if (!_isEditing) {
              _selectedCategoryId = null;
            }
          }
        });
      },
      onError: _onStreamError,
    );
  }

  ({bool isExpression, int? amountMinor, bool isInvalid}) _evaluateAmount() {
    final raw = _amountController.text.trim();
    if (raw.isEmpty) {
      return (isExpression: false, amountMinor: null, isInvalid: false);
    }
    final isExpr = ExpressionParser.isExpression(raw);
    final minor = ExpressionParser.evaluateToMinor(
      raw,
      decimalDigits: _currencyInfo.decimalDigits,
    );
    if (minor == null || minor < 0) {
      return (isExpression: isExpr, amountMinor: null, isInvalid: true);
    }
    return (isExpression: isExpr, amountMinor: minor, isInvalid: false);
  }

  ({
    SplitResult result,
    int allocatedBarValue,
    int targetBarValue,
    String? barStatusLabel,
    bool hasInputError,
  }) _computeSplit(int totalMinor) {
    final mode = _effectiveSplitMode;
    if (mode == SplitMode.none) {
      return (
        result: const SplitResult(
          allocations: [],
          remainingMinor: 0,
          isValid: true,
        ),
        allocatedBarValue: 0,
        targetBarValue: totalMinor,
        barStatusLabel: null,
        hasInputError: false,
      );
    }

    final decimalDigits = _currencyInfo.decimalDigits;
    var hasInputError = false;
    final inputs = <SplitParticipantInput>[];
    var sumExactOrAdj = 0;
    var sumBps = 0;
    var sumShares = 0;

    switch (mode) {
      case SplitMode.none:
        break;
      case SplitMode.equal:
        for (final member in _members) {
          if (_includedMemberIds.contains(member.id)) {
            inputs.add(SplitParticipantInput(personId: member.id));
          }
        }
      case SplitMode.exact:
        for (final member in _members) {
          final raw = (_splitControllers[member.id]?.text ?? '').trim();
          int? minor;
          if (raw.isEmpty) {
            minor = 0;
          } else {
            minor = ExpressionParser.evaluateToMinor(
              raw,
              decimalDigits: decimalDigits,
            );
            if (minor == null || minor < 0) {
              hasInputError = true;
              minor = 0;
            }
          }
          sumExactOrAdj += minor;
          inputs.add(
            SplitParticipantInput(personId: member.id, exactMinor: minor),
          );
        }
      case SplitMode.percent:
        for (final member in _members) {
          final raw = (_splitControllers[member.id]?.text ?? '').trim();
          int bps = 0;
          if (raw.isNotEmpty) {
            final parsed = ExpressionParser.evaluate(raw);
            final scaled = parsed == null ? double.nan : parsed * 100;
            if (parsed == null ||
                parsed < 0 ||
                !scaled.isFinite ||
                parsed > 10000) {
              hasInputError = true;
            } else {
              bps = scaled.round();
            }
          }
          sumBps += bps;
          inputs.add(
            SplitParticipantInput(personId: member.id, percentBps: bps),
          );
        }
      case SplitMode.shares:
        for (final member in _members) {
          final raw = (_splitControllers[member.id]?.text ?? '').trim();
          int shares = 0;
          if (raw.isNotEmpty) {
            final parsed = int.tryParse(raw);
            if (parsed == null || parsed < 0) {
              hasInputError = true;
            } else {
              shares = parsed;
            }
          }
          sumShares += shares;
          inputs.add(
            SplitParticipantInput(personId: member.id, shares: shares),
          );
        }
      case SplitMode.adjustment:
        for (final member in _members) {
          final raw = (_splitControllers[member.id]?.text ?? '').trim();
          int adj = 0;
          if (raw.isNotEmpty) {
            final parsed = ExpressionParser.evaluateToMinor(
              raw,
              decimalDigits: decimalDigits,
            );
            if (parsed == null) {
              hasInputError = true;
            } else {
              adj = parsed;
            }
          }
          sumExactOrAdj += adj;
          inputs.add(
            SplitParticipantInput(personId: member.id, adjustmentMinor: adj),
          );
        }
    }

    final result = SplitEngine.allocate(
      totalMinor: totalMinor < 0 ? 0 : totalMinor,
      mode: mode,
      participants: inputs,
    );

    int allocatedBarValue = 0;
    int targetBarValue = totalMinor;
    String? barStatusLabel;

    switch (mode) {
      case SplitMode.none:
        break;
      case SplitMode.equal:
        if (result.isValid && totalMinor > 0) {
          allocatedBarValue = totalMinor;
          targetBarValue = totalMinor;
          barStatusLabel = '100% allocated';
        } else {
          allocatedBarValue = 0;
          targetBarValue = totalMinor;
          barStatusLabel = inputs.isEmpty
              ? 'Select at least one person'
              : '0% allocated';
        }
      case SplitMode.exact:
        allocatedBarValue = sumExactOrAdj;
        targetBarValue = totalMinor;
        barStatusLabel = null;
      case SplitMode.percent:
        allocatedBarValue = sumBps;
        targetBarValue = SplitEngine.totalPercentBps;
        if (sumBps == SplitEngine.totalPercentBps) {
          barStatusLabel = '100% allocated';
        } else if (sumBps > SplitEngine.totalPercentBps) {
          final over = _formatPercentNumber(sumBps - SplitEngine.totalPercentBps);
          barStatusLabel = 'Over by $over%';
        } else {
          final left = _formatPercentNumber(SplitEngine.totalPercentBps - sumBps);
          barStatusLabel = '$left% left';
        }
      case SplitMode.shares:
        if (result.isValid && totalMinor > 0) {
          allocatedBarValue = totalMinor;
          targetBarValue = totalMinor;
          barStatusLabel =
              '$sumShares ${sumShares == 1 ? 'share' : 'shares'} total';
        } else {
          allocatedBarValue = 0;
          targetBarValue = totalMinor > 0 ? totalMinor : 1;
          barStatusLabel = sumShares <= 0
              ? 'Enter shares above zero'
              : '0% allocated';
        }
      case SplitMode.adjustment:
        if (sumExactOrAdj > totalMinor) {
          allocatedBarValue = sumExactOrAdj;
          targetBarValue = totalMinor;
      final trimZeroDecimals = _prefsRepo.getTrimZeroDecimals();
      final over = sumExactOrAdj - totalMinor;
      barStatusLabel =
          'Over by ${Money(over, _currencyCode).format(trimZeroDecimals: trimZeroDecimals)}';
        } else if (!result.isValid) {
          allocatedBarValue = sumExactOrAdj.clamp(0, totalMinor);
          targetBarValue = totalMinor;
          barStatusLabel = result.error ?? 'Check adjustments';
        } else {
          allocatedBarValue = totalMinor;
          targetBarValue = totalMinor;
          barStatusLabel = '100% allocated';
        }
    }

    return (
      result: result,
      allocatedBarValue: allocatedBarValue,
      targetBarValue: targetBarValue,
      barStatusLabel: barStatusLabel,
      hasInputError: hasInputError,
    );
  }

  ({Map<String, int> payments, int sumMinor, bool isValid}) _computePayments(
    int totalMinor,
  ) {
    if (!_shouldShowSplitSection) {
      return (payments: const {}, sumMinor: 0, isValid: true);
    }
    if (_members.isEmpty) {
      return (payments: const {}, sumMinor: 0, isValid: false);
    }

    if (!_isMultiPayer) {
      final payerId = _singlePayerId ?? _members.first.id;
      return (
        payments: {payerId: totalMinor},
        sumMinor: totalMinor,
        isValid: totalMinor > 0,
      );
    }

    final map = <String, int>{};
    var sum = 0;
    var hasError = false;

    for (final member in _members) {
      final raw = (_payerControllers[member.id]?.text ?? '').trim();
      if (raw.isEmpty) continue;
      final minor = ExpressionParser.evaluateToMinor(
        raw,
        decimalDigits: _currencyInfo.decimalDigits,
      );
      if (minor == null || minor < 0) {
        hasError = true;
        continue;
      }
      sum += minor;
      if (minor > 0) {
        map[member.id] = minor;
      }
    }

    final isValid =
        !hasError && map.isNotEmpty && totalMinor > 0 && sum == totalMinor;
    return (payments: map, sumMinor: sum, isValid: isValid);
  }

  void _onSplitModeChanged(SplitMode nextMode) {
    if (_splitMode == nextMode) return;
    setState(() {
      _splitMode = nextMode;
      _errorMessage = null;
      for (final controller in _splitControllers.values) {
        controller.clear();
      }
      if (nextMode == SplitMode.shares) {
        for (final member in _members) {
          if (_includedMemberIds.contains(member.id) ||
              _includedMemberIds.isEmpty) {
            _splitControllers[member.id]?.text = '1';
          }
        }
      }
    });
  }

  void _onTypeChanged(TransactionType nextType) {
    if (_type == nextType) return;
    setState(() {
      _type = nextType;
      _errorMessage = null;
    });
    _subscribeCategories();
  }

  void _onSpaceSelected(Space space) {
    if (_selectedSpaceId == space.id) return;
    setState(() {
      _selectedSpaceId = space.id;
      _didSeedInitialMembers = false;
      _didReceiveActiveMembers = false;
      _isMultiPayer = false;
      _singlePayerId = null;
      _splitMode = SplitMode.equal;
      _errorMessage = null;
      for (final controller in _splitControllers.values) {
        controller.clear();
      }
      for (final controller in _payerControllers.values) {
        controller.clear();
      }
      if (_isEditing) {
        final isOriginalSpace =
            space.id == widget.existing!.transaction.spaceId;
        _preserveUnsplitOnEdit = isOriginalSpace
            ? widget.existing!.transaction.splitMode == SplitMode.none
            : false;
        if (isOriginalSpace) {
          _didRestoreExistingSplit = false;
        }
      }
      if (space.kind != SpaceKind.personal &&
          _type == TransactionType.income) {
        _type = TransactionType.expense;
        _subscribeCategories();
      } else if (space.kind == SpaceKind.personal && _isPoolType) {
        _type = TransactionType.expense;
        _subscribeCategories();
      }
    });
    _subscribeMembers(space.id);
  }

  Future<void> _openSpacePicker() async {
    if (_unlockedSpaces.isEmpty) return;
    final selected = await showModalBottomSheet<Space>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final palette = ctx.palette;
        final textTheme = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Text('Choose space', style: textTheme.titleLarge),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _unlockedSpaces.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final space = _unlockedSpaces[index];
                    final isCurrent = space.id == _selectedSpace?.id;
                    return ListTile(
                      leading: SpaceBadge(
                        iconKey: space.iconKey.isNotEmpty
                            ? space.iconKey
                            : space.kind.defaultIconKey,
                        colorKey: space.colorKey,
                        size: 36,
                        iconSize: 18,
                      ),
                      title: Text(space.title, style: textTheme.bodyLarge),
                      subtitle: Text(
                        space.kind.label,
                        style: textTheme.bodySmall,
                      ),
                      trailing: isCurrent
                          ? Icon(Icons.check_rounded, color: palette.accent)
                          : null,
                      onTap: () => Navigator.of(ctx).pop(space),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    if (selected != null && mounted) {
      _onSpaceSelected(selected);
    }
  }

  Future<void> _openCategoryPicker() async {
    final selected = await showModalBottomSheet<Category>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final palette = ctx.palette;
        final textTheme = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Text('Choose category', style: textTheme.titleLarge),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _categories.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final category = _categories[index];
                    final isCurrent = category.id == _selectedCategoryId;
                    return ListTile(
                      leading: SpaceBadge(
                        iconKey: category.iconKey,
                        colorKey: category.colorKey,
                        size: 36,
                        iconSize: 18,
                      ),
                      title: Text(category.name, style: textTheme.bodyLarge),
                      trailing: isCurrent
                          ? Icon(Icons.check_rounded, color: palette.accent)
                          : null,
                      onTap: () => Navigator.of(ctx).pop(category),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    if (selected != null && mounted) {
      setState(() => _selectedCategoryId = selected.id);
    }
  }

  Future<void> _openSinglePayerPicker() async {
    if (_members.isEmpty) return;
    final selected = await showModalBottomSheet<Person>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final palette = ctx.palette;
        final textTheme = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Text(
                  _type == TransactionType.poolIn ? 'Contributed by' : 'Paid by',
                  style: textTheme.titleLarge,
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _members.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final member = _members[index];
                    final isCurrent = member.id == _singlePayerId;
                    return ListTile(
                      leading: PersonAvatar(
                        name: member.name,
                        colorKey: member.avatarColorKey,
                        isSelf: member.isSelf,
                        size: 32,
                      ),
                      title: Text(
                        member.isSelf
                            ? resolveSelfDisplayName(member)
                            : member.name,
                        style: textTheme.bodyLarge,
                      ),
                      trailing: isCurrent
                          ? Icon(Icons.check_rounded, color: palette.accent)
                          : null,
                      onTap: () => Navigator.of(ctx).pop(member),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    if (selected != null && mounted) {
      setState(() => _singlePayerId = selected.id);
    }
  }

  Future<void> _pickDate() async {
    final current = DateTime.fromMillisecondsSinceEpoch(_occurredAtMs);
    final initial = current.isBefore(DateTime(2020))
        ? DateTime(2020)
        : current.isAfter(DateTime(2035, 12, 31))
            ? DateTime(2035, 12, 31)
            : current;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035, 12, 31),
    );
    if (picked != null && mounted) {
      setState(() {
        _occurredAtMs = DateTime(
          picked.year,
          picked.month,
          picked.day,
          current.hour,
          current.minute,
        ).millisecondsSinceEpoch;
      });
    }
  }

  Future<void> _save() async {
    if (_isSaving) return;

    final space = _selectedSpace;
    if (space == null) {
      setState(() => _errorMessage = 'Choose a space to save this entry.');
      return;
    }
    if (space.isLocked) {
      setState(
        () => _errorMessage =
            'This space is locked. Unlock it before saving changes.',
      );
      return;
    }

    final amountEval = _evaluateAmount();
    final totalMinor = amountEval.amountMinor;
    if (amountEval.isInvalid || totalMinor == null || totalMinor <= 0) {
      setState(() => _errorMessage = 'Enter a valid amount greater than zero.');
      return;
    }

    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _errorMessage = 'Enter a title for this entry.');
      return;
    }

    final effectiveMode = _effectiveSplitMode;
    final splitState = _computeSplit(totalMinor);
    final paymentState = _computePayments(totalMinor);

    if (effectiveMode != SplitMode.none) {
      if (splitState.hasInputError || !splitState.result.isValid) {
        setState(
          () => _errorMessage =
              splitState.result.error ?? 'Check split amounts before saving.',
        );
        return;
      }
      if (!paymentState.isValid) {
        setState(
          () => _errorMessage = 'Payments must match the total amount.',
        );
        return;
      }
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final existing = widget.existing;
      final txId = existing?.transaction.id ?? _uuid.v4();
      final noteText = _noteController.text.trim();

      final preservedPlanItemId = existing != null
          ? (space.id == existing.transaction.spaceId
              ? existing.transaction.planItemId
              : null)
          : (space.id == widget.initialSpaceId
              ? widget.initialPlanItemId
              : null);

      final transaction = LedgerTransaction(
        id: txId,
        spaceId: space.id,
        title: title,
        note: noteText.isEmpty ? null : noteText,
        type: _type,
        amountMinor: totalMinor,
        currencyCode: space.currencyCode,
        paymentMethod: _paymentMethod,
        splitMode: effectiveMode,
        categoryId: _selectedCategoryId,
        planItemId: preservedPlanItemId,
        occurredAtMs: _occurredAtMs,
        sync: existing?.transaction.sync ?? SyncMetadata.initial(nowMs: now),
      );

      final existingPaymentsByPerson = {
        for (final p in existing?.payments ?? const <TransactionPayment>[])
          p.personId: p,
      };
      final existingSplitsByPerson = {
        for (final s in existing?.splits ?? const <TransactionSplit>[])
          s.personId: s,
      };

      final List<TransactionPayment> payments;
      if (_isPoolType) {
        final payerId = _singlePayerId ?? selfPersonId;
        payments = [
          TransactionPayment(
            id: existingPaymentsByPerson[payerId]?.id ?? _uuid.v4(),
            transactionId: txId,
            personId: payerId,
            amountMinor: totalMinor,
            sync: existingPaymentsByPerson[payerId]?.sync ??
                SyncMetadata.initial(nowMs: now),
          ),
        ];
      } else if (effectiveMode == SplitMode.none) {
        payments = const <TransactionPayment>[];
      } else {
        payments = [
          for (final entry in paymentState.payments.entries)
            TransactionPayment(
              id: existingPaymentsByPerson[entry.key]?.id ?? _uuid.v4(),
              transactionId: txId,
              personId: entry.key,
              amountMinor: entry.value,
              sync: existingPaymentsByPerson[entry.key]?.sync ??
                  SyncMetadata.initial(nowMs: now),
            ),
        ];
      }

      final splits = effectiveMode == SplitMode.none
          ? const <TransactionSplit>[]
          : [
              for (final alloc in splitState.result.allocations)
                TransactionSplit(
                  id: existingSplitsByPerson[alloc.personId]?.id ?? _uuid.v4(),
                  transactionId: txId,
                  personId: alloc.personId,
                  shareMinor: alloc.shareMinor,
                  inputValue: alloc.inputValue,
                  sync: existingSplitsByPerson[alloc.personId]?.sync ??
                      SyncMetadata.initial(nowMs: now),
                ),
            ];

      await _txRepo.saveTransaction(
        transaction: transaction,
        payments: payments,
        splits: splits,
      );
      if (!space.isArchived) {
        await _prefsRepo.setLastUsedSpaceId(space.id);
      }
      await AppHaptics.medium();

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on SpaceLockedException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = e.message.isNotEmpty
            ? e.message
            : 'This space is locked and cannot be edited.';
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Could not save entry. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    final amountEval = _evaluateAmount();
    final totalMinor = amountEval.amountMinor ?? 0;
    final splitState = _computeSplit(totalMinor);
    final paymentState = _computePayments(totalMinor);

    final hasValidAmount =
        !amountEval.isInvalid && amountEval.amountMinor != null && totalMinor > 0;
    final hasTitle = _titleController.text.trim().isNotEmpty;
    final splitOk = _effectiveSplitMode == SplitMode.none ||
        (!splitState.hasInputError &&
            splitState.result.isValid &&
            paymentState.isValid);
    final isSelectedSpaceLocked = _selectedSpace?.isLocked == true;
    final canSave = !_isSaving &&
        _selectedSpace != null &&
        !isSelectedSpaceLocked &&
        hasValidAmount &&
        hasTitle &&
        splitOk;

    final allocationByPerson = {
      for (final a in splitState.result.allocations) a.personId: a.shareMinor,
    };

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (context, scrollController) {
          return DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppRadii.xl),
              ),
              border: Border(
                top: BorderSide(color: palette.hairline, width: 1),
              ),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.hairline,
                      borderRadius: AppRadii.pillBorder,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.sm,
                    AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _headerTitle,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).maybePop(false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    children: [
                    _buildAmountInput(context, amountEval),
                    const SizedBox(height: AppSpacing.md),
                    if (_shouldShowTypeToggle) ...[
                      SlidingSegmentedControl<TransactionType>(
                        options: const [
                          SegmentOption(
                            value: TransactionType.expense,
                            label: 'Expense',
                          ),
                          SegmentOption(
                            value: TransactionType.income,
                            label: 'Income',
                          ),
                        ],
                        selected: _type == TransactionType.income
                            ? TransactionType.income
                            : TransactionType.expense,
                        onChanged: _onTypeChanged,
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ] else if (_shouldShowPoolTypeToggle) ...[
                      SlidingSegmentedControl<TransactionType>(
                        options: const [
                          SegmentOption(
                            value: TransactionType.expense,
                            label: 'Expense',
                          ),
                          SegmentOption(
                            value: TransactionType.poolIn,
                            label: 'Pool in',
                          ),
                          SegmentOption(
                            value: TransactionType.poolOut,
                            label: 'Pool out',
                          ),
                        ],
                        selected: switch (_type) {
                          TransactionType.poolIn => TransactionType.poolIn,
                          TransactionType.poolOut => TransactionType.poolOut,
                          _ => TransactionType.expense,
                        },
                        onChanged: _onTypeChanged,
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ] else if (_isPoolType) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: _type == TransactionType.poolIn
                                ? palette.inflowSubtle
                                : palette.surfaceRaised,
                            borderRadius: AppRadii.pillBorder,
                            border: Border.all(color: palette.hairline),
                          ),
                          child: Text(
                            _type == TransactionType.poolIn
                                ? 'Pool fund'
                                : 'Pool expense',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: _type == TransactionType.poolIn
                                  ? palette.inflow
                                  : palette.inkSecondary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (widget.initialPlanItemTitle != null &&
                        widget.initialPlanItemTitle!.trim().isNotEmpty &&
                        _selectedSpace?.id == widget.initialSpaceId) ...[
                      _buildPlanLinkBadge(
                        context,
                        widget.initialPlanItemTitle!.trim(),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    _buildMetadataChips(context),
                    const SizedBox(height: AppSpacing.lg),
                    TextField(
                      key: const Key('quick_add_title_field'),
                      controller: _titleController,
                      focusNode: _titleFocusNode,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: _showNoteField
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onSubmitted: (_) {
                        if (_showNoteField) {
                          _noteFocusNode.requestFocus();
                        } else {
                          _titleFocusNode.unfocus();
                          FocusManager.instance.primaryFocus?.unfocus();
                        }
                      },
                      decoration: const InputDecoration(
                        labelText: 'Title',
                        hintText: 'What was this for?',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    if (_showNoteField)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: TextField(
                          key: const Key('quick_add_note_field'),
                          controller: _noteController,
                          focusNode: _noteFocusNode,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) {
                            _noteFocusNode.unfocus();
                            FocusManager.instance.primaryFocus?.unfocus();
                          },
                          maxLines: 2,
                          minLines: 1,
                          decoration: const InputDecoration(
                            labelText: 'Note',
                            hintText: 'Optional details',
                          ),
                        ),
                      )
                    else
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () {
                            setState(() => _showNoteField = true);
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _noteFocusNode.requestFocus();
                            });
                          },
                          icon: const Icon(Icons.notes_rounded, size: 16),
                          label: const Text('Add note'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: AppSpacing.xs,
                            ),
                            minimumSize: const Size(0, 40),
                          ),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Payment method',
                      style: theme.textTheme.labelMedium,
                    ),
                    const SizedBox(height: AppSpacing.xs + 2),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      children: [
                        for (final method in PaymentMethod.values)
                          ChoiceChip(
                            label: Text(method.label),
                            selected: _paymentMethod == method,
                            onSelected: (_) {
                              AppHaptics.selection();
                              setState(() => _paymentMethod = method);
                            },
                          ),
                      ],
                    ),
                    if (_shouldShowPoolPayerPicker) ...[
                      const SizedBox(height: AppSpacing.lg),
                      _buildPoolPayerRow(context),
                    ],
                    if (_shouldShowSplitSection) ...[
                      const SizedBox(height: AppSpacing.xl),
                      const Divider(height: 1),
                      const SizedBox(height: AppSpacing.lg),
                      _buildSplitSection(
                        context,
                        totalMinor: totalMinor,
                        splitState: splitState,
                        paymentState: paymentState,
                        allocationByPerson: allocationByPerson,
                      ),
                    ],
                    if (_errorMessage != null) ...[
                      const SizedBox(height: AppSpacing.lg),
                      _buildErrorBanner(context, _errorMessage!),
                    ],
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.md + (bottomInset > 0 ? 0 : safeBottom),
                ),
                decoration: BoxDecoration(
                  color: palette.surface,
                  border: Border(
                    top: BorderSide(color: palette.hairline, width: 1),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isSelectedSpaceLocked)
                      Container(
                        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.sm,
                        ),
                        decoration: BoxDecoration(
                          color: palette.plannedSubtle,
                          borderRadius: AppRadii.smBorder,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.lock_outline_rounded,
                              size: 16,
                              color: palette.planned,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                'This space is locked. Unlock it to save changes.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: palette.inkPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    FilledButton(
                      key: const Key('quick_add_save_button'),
                      onPressed: canSave ? _save : null,
                      child: _isSaving
                          ? SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onAccent,
                              ),
                            )
                          : Text(_submitLabel),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
      ),
    );
  }

  Widget _buildAmountInput(
    BuildContext context,
    ({bool isExpression, int? amountMinor, bool isInvalid}) eval,
  ) {
    final palette = context.palette;
    final symbol = _currencyInfo.symbol;

    Widget previewChild;
    if (eval.isExpression && !eval.isInvalid && eval.amountMinor != null) {
      previewChild = Container(
        key: ValueKey('expr_ok_${eval.amountMinor}'),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: palette.accentSubtle,
          borderRadius: AppRadii.pillBorder,
        ),
        child: Text(
          '= ${Money(eval.amountMinor!, _currencyCode).format(trimZeroDecimals: _prefsRepo.getTrimZeroDecimals())}',
          style: AppTypography.amountSmall(palette).copyWith(
            color: palette.accent,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    } else if (eval.isExpression && eval.isInvalid) {
      previewChild = Container(
        key: const ValueKey('expr_err'),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: palette.outflowSubtle,
          borderRadius: AppRadii.pillBorder,
        ),
        child: Text(
          'Invalid expression',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: palette.outflow,
              ),
        ),
      );
    } else {
      previewChild = Text(
        'Supports +, -, *, /',
        key: const ValueKey('expr_hint'),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: palette.inkMuted,
            ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const Key('quick_add_amount_field'),
          controller: _amountController,
          focusNode: _amountFocusNode,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _titleFocusNode.requestFocus(),
          autocorrect: false,
          enableSuggestions: false,
          style: AppTypography.amountHero(palette),
          decoration: InputDecoration(
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            errorBorder: InputBorder.none,
            focusedErrorBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.sm,
            ),
            hintText: '0',
            hintStyle: AppTypography.amountHero(palette).copyWith(
              color: palette.inkMuted,
            ),
            prefixText: symbol,
            prefixStyle: AppTypography.amountHero(palette).copyWith(
              color: palette.inkSecondary,
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: AppMotion.effective(context, AppMotion.fast),
          switchInCurve: AppMotion.easeOut,
          switchOutCurve: AppMotion.easeOut,
          child: previewChild,
        ),
      ],
    );
  }

  Widget _buildPlanLinkBadge(BuildContext context, String planItemTitle) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: const Key('quick_add_plan_link_badge'),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs + 1,
        ),
        decoration: BoxDecoration(
          color: palette.plannedSubtle,
          borderRadius: AppRadii.pillBorder,
          border: Border.all(
            color: palette.planned.withValues(alpha: 0.3),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.link_rounded,
              size: 14,
              color: palette.planned,
            ),
            const SizedBox(width: AppSpacing.xs + 2),
            Flexible(
              child: Text(
                'Linked to plan: $planItemTitle',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.inkPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPoolPayerRow(BuildContext context) {
    Person? singlePayer;
    for (final m in _members) {
      if (m.id == _singlePayerId) {
        singlePayer = m;
        break;
      }
    }
    singlePayer ??= _members.isNotEmpty ? _members.first : null;
    if (singlePayer == null) return const SizedBox.shrink();

    final label =
        _type == TransactionType.poolIn ? 'Contributed by' : 'Paid by';
    return Row(
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(width: AppSpacing.sm),
        Flexible(
          child: _PickerChip(
            key: const Key('quick_add_pool_payer_chip'),
            icon: PersonAvatar(
              name: singlePayer.name,
              colorKey: singlePayer.avatarColorKey,
              isSelf: singlePayer.isSelf,
              size: 20,
            ),
            label: singlePayer.isSelf
                ? resolveSelfDisplayName(singlePayer)
                : singlePayer.name,
            showChevron: _members.length > 1,
            onTap: _members.length > 1 ? _openSinglePayerPicker : null,
          ),
        ),
      ],
    );
  }

  Widget _buildMetadataChips(BuildContext context) {
    final palette = context.palette;
    final space = _selectedSpace;
    Category? selectedCategory;
    for (final cat in _categories) {
      if (cat.id == _selectedCategoryId) {
        selectedCategory = cat;
        break;
      }
    }

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        _PickerChip(
          key: const Key('quick_add_space_chip'),
          icon: space != null
              ? SpaceBadge(
                  iconKey: space.iconKey.isNotEmpty
                      ? space.iconKey
                      : space.kind.defaultIconKey,
                  colorKey: space.colorKey,
                  size: 20,
                  iconSize: 12,
                  borderRadius: 6,
                )
              : Icon(
                  Icons.folder_outlined,
                  size: 16,
                  color: palette.inkSecondary,
                ),
          label: space?.title ?? 'Select space',
          showChevron: _unlockedSpaces.length > 1,
          onTap: _unlockedSpaces.isNotEmpty ? _openSpacePicker : null,
        ),
        _PickerChip(
          key: const Key('quick_add_category_chip'),
          icon: selectedCategory != null
              ? SpaceBadge(
                  iconKey: selectedCategory.iconKey,
                  colorKey: selectedCategory.colorKey,
                  size: 20,
                  iconSize: 12,
                  borderRadius: 6,
                )
              : Icon(
                  Icons.category_outlined,
                  size: 16,
                  color: palette.inkSecondary,
                ),
          label: selectedCategory?.name ?? 'Category',
          showChevron: true,
          onTap: _categories.isNotEmpty ? _openCategoryPicker : null,
        ),
        _PickerChip(
          key: const Key('quick_add_date_chip'),
          icon: Icon(
            Icons.calendar_today_rounded,
            size: 15,
            color: palette.inkSecondary,
          ),
          label: formatShortDate(_occurredAtMs),
          showChevron: false,
          onTap: _pickDate,
        ),
      ],
    );
  }

  Widget _buildSplitSection(
    BuildContext context, {
    required int totalMinor,
    required ({
      SplitResult result,
      int allocatedBarValue,
      int targetBarValue,
      String? barStatusLabel,
      bool hasInputError,
    }) splitState,
    required ({Map<String, int> payments, int sumMinor, bool isValid})
        paymentState,
    required Map<String, int> allocationByPerson,
  }) {
    final palette = context.palette;
    final theme = Theme.of(context);

    Person? singlePayer;
    for (final m in _members) {
      if (m.id == _singlePayerId) {
        singlePayer = m;
        break;
      }
    }
    singlePayer ??= _members.isNotEmpty ? _members.first : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('Paid by', style: theme.textTheme.titleSmall),
            const SizedBox(width: AppSpacing.sm),
            if (!_isMultiPayer && singlePayer != null)
              Flexible(
                child: _PickerChip(
                  key: const Key('quick_add_payer_chip'),
                  icon: PersonAvatar(
                    name: singlePayer.name,
                    colorKey: singlePayer.avatarColorKey,
                    isSelf: singlePayer.isSelf,
                    size: 20,
                  ),
                  label: singlePayer.isSelf
                      ? resolveSelfDisplayName(singlePayer)
                      : singlePayer.name,
                  showChevron: _members.length > 1,
                  onTap: _members.length > 1 ? _openSinglePayerPicker : null,
                ),
              )
            else
              const Spacer(),
            if (_members.length > 1) ...[
              const SizedBox(width: AppSpacing.sm),
              FilterChip(
                key: const Key('quick_add_multi_payer_toggle'),
                label: const Text('Split payment'),
                selected: _isMultiPayer,
                onSelected: (selected) {
                  AppHaptics.selection();
                  setState(() {
                    _isMultiPayer = selected;
                    _errorMessage = null;
                  });
                },
              ),
            ],
          ],
        ),
        if (_isMultiPayer) ...[
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: palette.surfaceRaised.withValues(alpha: 0.55),
              borderRadius: AppRadii.mdBorder,
              border: Border.all(color: palette.hairline, width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final member in _members) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                    child: Row(
                      children: [
                        PersonAvatar(
                          name: member.name,
                          colorKey: member.avatarColorKey,
                          isSelf: member.isSelf,
                          size: 28,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            member.isSelf
                                ? resolveSelfDisplayName(member)
                                : member.name,
                            style: theme.textTheme.bodyMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SizedBox(
                          width: 96,
                          child: TextField(
                            key: Key('quick_add_payer_input_${member.id}'),
                            controller: _payerControllers[member.id],
                            textAlign: TextAlign.end,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) =>
                                FocusManager.instance.primaryFocus?.unfocus(),
                            style: AppTypography.amountSmall(palette).copyWith(
                              color: palette.inkPrimary,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: AppSpacing.xs + 2,
                              ),
                              prefixText: _currencyInfo.symbol,
                              hintText: '0',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Paid ${Money(paymentState.sumMinor, _currencyCode).format(trimZeroDecimals: _prefsRepo.getTrimZeroDecimals())} of ${Money(totalMinor, _currencyCode).format(trimZeroDecimals: _prefsRepo.getTrimZeroDecimals())}',
                  textAlign: TextAlign.end,
                  style: AppTypography.amountSmall(palette).copyWith(
                    color: paymentState.isValid
                        ? palette.inflow
                        : palette.outflow,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        Text('Split mode', style: theme.textTheme.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < _editableSplitModes.length; i++) ...[
                if (i > 0) const SizedBox(width: AppSpacing.xs + 2),
                ChoiceChip(
                  label: Text(_editableSplitModes[i].shortLabel),
                  selected: _splitMode == _editableSplitModes[i],
                  onSelected: (_) {
                    AppHaptics.selection();
                    _onSplitModeChanged(_editableSplitModes[i]);
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        SplitAllocatorBar(
          allocatedMinor: splitState.allocatedBarValue,
          targetMinor: splitState.targetBarValue,
          statusLabel: splitState.barStatusLabel,
          currencyCode: _currencyCode,
        ),
        const SizedBox(height: AppSpacing.md),
        for (var i = 0; i < _members.length; i++) ...[
          _buildParticipantRow(
            context,
            member: _members[i],
            allocatedMinor: allocationByPerson[_members[i].id] ?? 0,
          ),
          if (i < _members.length - 1) const Divider(height: 1),
        ],
      ],
    );
  }

  Widget _buildParticipantRow(
    BuildContext context, {
    required Person member,
    required int allocatedMinor,
  }) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final isIncluded = _includedMemberIds.contains(member.id);

    Widget inputControl;
    if (_splitMode == SplitMode.equal) {
      inputControl = Checkbox(
        key: Key('quick_add_member_checkbox_${member.id}'),
        value: isIncluded,
        onChanged: (checked) {
          AppHaptics.selection();
          setState(() {
            if (checked == true) {
              _includedMemberIds.add(member.id);
            } else {
              _includedMemberIds.remove(member.id);
            }
            _errorMessage = null;
          });
        },
      );
    } else {
      final (prefix, suffix, signed) = switch (_splitMode) {
        SplitMode.exact => (_currencyInfo.symbol, null, false),
        SplitMode.percent => (null, '%', false),
        SplitMode.shares => (null, '×', false),
        SplitMode.adjustment => ('±', null, true),
        _ => (null, null, false),
      };
      inputControl = SizedBox(
        width: 72,
        child: TextField(
          key: Key('quick_add_split_input_${member.id}'),
          controller: _splitControllers[member.id],
          textAlign: TextAlign.end,
          keyboardType: TextInputType.numberWithOptions(
            decimal: _splitMode != SplitMode.shares,
            signed: signed,
          ),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          style: AppTypography.amountSmall(palette).copyWith(
            color: palette.inkPrimary,
          ),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs + 2,
            ),
            prefixText: prefix,
            suffixText: suffix,
            hintText: '0',
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          PersonAvatar(
            name: member.name,
            colorKey: member.avatarColorKey,
            isSelf: member.isSelf,
            size: 32,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  member.isSelf ? resolveSelfDisplayName(member) : member.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (_historicalOnlyMemberIds.contains(member.id) &&
                    member.name != 'Former member')
                  Text(
                    'Former member',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkMuted,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          inputControl,
          const SizedBox(width: AppSpacing.sm),
          SizedBox(
            width: 68,
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: AnimatedAmount(
                  money: Money(allocatedMinor, _currencyCode),
                  trimZeroDecimals: _prefsRepo.getTrimZeroDecimals(),
                  style: AppTypography.amountSmall(palette).copyWith(
                    color: _splitMode == SplitMode.equal && !isIncluded
                        ? palette.inkMuted
                        : palette.inkPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, String message) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: palette.outflowSubtle,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(
          color: palette.outflow.withValues(alpha: 0.4),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: palette.outflow,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.outflow,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatMajorInput(int amountMinor, int decimalDigits) {
    if (decimalDigits <= 0) return amountMinor.toString();
    final isNeg = amountMinor < 0;
    final absMinor = amountMinor.abs();
    final scale = _pow10(decimalDigits);
    final whole = absMinor ~/ scale;
    final frac = absMinor % scale;
    final sign = isNeg ? '-' : '';
    if (frac == 0) return '$sign$whole';
    var fracStr = frac.toString().padLeft(decimalDigits, '0');
    while (fracStr.endsWith('0')) {
      fracStr = fracStr.substring(0, fracStr.length - 1);
    }
    return '$sign$whole.$fracStr';
  }

  static String _formatPercentNumber(int bps) {
    final isNeg = bps < 0;
    final absBps = bps.abs();
    final whole = absBps ~/ 100;
    final frac = absBps % 100;
    final sign = isNeg ? '-' : '';
    if (frac == 0) return '$sign$whole';
    var fracStr = frac.toString().padLeft(2, '0');
    while (fracStr.endsWith('0')) {
      fracStr = fracStr.substring(0, fracStr.length - 1);
    }
    return '$sign$whole.$fracStr';
  }

  static int _pow10(int exponent) {
    var result = 1;
    for (var i = 0; i < exponent; i++) {
      result *= 10;
    }
    return result;
  }
}

class _PickerChip extends StatelessWidget {
  final Widget icon;
  final String label;
  final bool showChevron;
  final VoidCallback? onTap;

  const _PickerChip({
    super.key,
    required this.icon,
    required this.label,
    required this.showChevron,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return TactilePressable(
      onTap: onTap,
      borderRadius: AppRadii.smBorder,
      haptic: onTap != null,
      child: Container(
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md - 2,
          vertical: AppSpacing.xs + 3,
        ),
        decoration: BoxDecoration(
          color: palette.surfaceRaised,
          borderRadius: AppRadii.smBorder,
          border: Border.all(color: palette.hairline, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: AppSpacing.xs + 2),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: palette.inkPrimary,
                    ),
              ),
            ),
            if (showChevron) ...[
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: palette.inkSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
