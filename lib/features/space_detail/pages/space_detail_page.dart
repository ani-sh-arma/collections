import 'dart:async';
import 'dart:convert';

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/utils/csv_exporter.dart';
import 'package:collections/core/utils/share_file_utils.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/quick_add/quick_add.dart';
import 'package:collections/features/spaces/spaces.dart';
import 'package:flutter/material.dart';

import '../activity/activity_tab.dart';
import '../balances/balances.dart';
import '../budgets/budgets_tab.dart';
import '../insights/insights_tab.dart';
import '../plan/plan.dart';
import '../sheet/sheet.dart';

enum _SpaceMenuAction {
  edit,
  addColumn,
  addToPool,
  spendFromPool,
  exportCsv,
  exportSpaceJson,
  pin,
  archive,
}

/// Unified detail host page that renders a [Space]'s enabled modules.
class SpaceDetailPage extends StatefulWidget {
  final String spaceId;
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final SettlementRepository? settlementRepository;
  final PlanRepository? planRepository;
  final BudgetRepository? budgetRepository;
  final CategoryRepository? categoryRepository;
  final PersonRepository? personRepository;
  final PreferencesRepository? preferencesRepository;
  final SheetRepository? sheetRepository;
  final BackupRepository? backupRepository;
  final Future<void> Function({
    required String content,
    required String fileName,
    String? text,
    String? subject,
    Rect? sharePositionOrigin,
  })? shareFile;

  const SpaceDetailPage({
    super.key,
    required this.spaceId,
    this.spaceRepository,
    this.transactionRepository,
    this.settlementRepository,
    this.planRepository,
    this.budgetRepository,
    this.categoryRepository,
    this.personRepository,
    this.preferencesRepository,
    this.sheetRepository,
    this.backupRepository,
    this.shareFile,
  });

  @override
  State<SpaceDetailPage> createState() => _SpaceDetailPageState();
}

class _SpaceDetailPageState extends State<SpaceDetailPage> {
  static const List<SpaceModule> _canonicalModuleOrder = [
    SpaceModule.activity,
    SpaceModule.balances,
    SpaceModule.statements,
    SpaceModule.sheet,
    SpaceModule.plan,
    SpaceModule.budgets,
    SpaceModule.insights,
  ];

  static const List<SpaceModule> _planModuleOrder = [
    SpaceModule.plan,
    SpaceModule.activity,
    SpaceModule.balances,
    SpaceModule.statements,
    SpaceModule.sheet,
    SpaceModule.budgets,
    SpaceModule.insights,
  ];

  static const List<SpaceModule> _collectionModuleOrder = [
    SpaceModule.sheet,
    SpaceModule.activity,
    SpaceModule.balances,
    SpaceModule.statements,
    SpaceModule.plan,
    SpaceModule.budgets,
    SpaceModule.insights,
  ];

  late SpaceRepository _spaceRepo;
  late TransactionRepository _transactionRepo;
  late SettlementRepository _settlementRepo;
  late PlanRepository _planRepo;
  late BudgetRepository _budgetRepo;
  late CategoryRepository _categoryRepo;
  late PersonRepository _personRepo;
  late PreferencesRepository _prefsRepo;
  late SheetRepository _sheetRepo;
  BackupRepository? _backupRepo;
  late Future<void> Function({
    required String content,
    required String fileName,
    String? text,
    String? subject,
    Rect? sharePositionOrigin,
  }) _shareFile;

  final GlobalKey _menuButtonKey = GlobalKey();
  late PageController _pageController;
  final SheetTabController _sheetTabController = SheetTabController();
  double _pageOffset = 0;
  int _activeIndex = 0;
  SpaceModule? _activeModule;
  String _budgetMonthKey = currentMonthKey();

  StreamSubscription<Space?>? _spaceSub;
  StreamSubscription<List<Category>>? _categoriesSub;
  StreamSubscription<List<Person>>? _peopleSub;
  StreamSubscription<List<Person>>? _membersSub;
  StreamSubscription<List<PlanItemWithActual>>? _planSub;
  StreamSubscription<SheetTotals>? _sheetTotalsSub;
  String? _sheetTotalsSpaceId;

  Space? _space;
  bool _loadingSpace = true;
  bool _togglingLock = false;
  bool _exporting = false;
  Object? _spaceError;
  Map<String, Category> _categoriesById = const {};
  Map<String, Person> _peopleById = const {};
  Map<String, String> _personNames = const {};
  List<Person> _members = const [];
  Map<String, int> _planActualById = const {};
  SheetTotals? _sheetTotals;
  int _nextPlanPosition = 0;

  String get _selfPersonId {
    for (final person in _peopleById.values) {
      if (person.isSelf) return person.id;
    }
    return seed.selfPersonId;
  }

  @override
  void initState() {
    super.initState();
    _resolveRepositories();
    _pageController = _createPageController();
    _subscribe();
  }

  PageController _createPageController() {
    final controller = PageController(keepPage: false);
    controller.addListener(_onPageScroll);
    return controller;
  }

  void _recreatePageController() {
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    _pageController = _createPageController();
  }

  void _resolveRepositories() {
    _spaceRepo = widget.spaceRepository ?? sl<SpaceRepository>();
    _transactionRepo =
        widget.transactionRepository ?? sl<TransactionRepository>();
    _settlementRepo =
        widget.settlementRepository ?? sl<SettlementRepository>();
    _planRepo = widget.planRepository ?? sl<PlanRepository>();
    _budgetRepo = widget.budgetRepository ?? sl<BudgetRepository>();
    _categoryRepo = widget.categoryRepository ?? sl<CategoryRepository>();
    _personRepo = widget.personRepository ?? sl<PersonRepository>();
    _prefsRepo = widget.preferencesRepository ?? sl<PreferencesRepository>();
    _sheetRepo = widget.sheetRepository ?? sl<SheetRepository>();
    _backupRepo =
        widget.backupRepository ??
        (sl.isRegistered<BackupRepository>() ? sl<BackupRepository>() : null);
    _shareFile = widget.shareFile ?? shareTextFile;
  }

  @override
  void didUpdateWidget(covariant SpaceDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final exportDepsChanged =
        oldWidget.backupRepository != widget.backupRepository ||
        oldWidget.shareFile != widget.shareFile;
    final reposChanged =
        oldWidget.spaceRepository != widget.spaceRepository ||
        oldWidget.transactionRepository != widget.transactionRepository ||
        oldWidget.settlementRepository != widget.settlementRepository ||
        oldWidget.planRepository != widget.planRepository ||
        oldWidget.budgetRepository != widget.budgetRepository ||
        oldWidget.categoryRepository != widget.categoryRepository ||
        oldWidget.personRepository != widget.personRepository ||
        oldWidget.preferencesRepository != widget.preferencesRepository ||
        oldWidget.sheetRepository != widget.sheetRepository;
    if (exportDepsChanged && !reposChanged && oldWidget.spaceId == widget.spaceId) {
      _backupRepo =
          widget.backupRepository ??
          (sl.isRegistered<BackupRepository>() ? sl<BackupRepository>() : null);
      _shareFile = widget.shareFile ?? shareTextFile;
    }
    if (oldWidget.spaceId != widget.spaceId || reposChanged) {
      _resolveRepositories();
      if (oldWidget.spaceId != widget.spaceId) {
        _recreatePageController();
      }
      _space = null;
      _loadingSpace = true;
      _spaceError = null;
      _activeIndex = 0;
      _pageOffset = 0;
      _activeModule = null;
      _nextPlanPosition = 0;
      _planActualById = const {};
      _sheetTotals = null;
      _sheetTotalsSpaceId = null;
      _sheetTotalsSub?.cancel();
      _sheetTotalsSub = null;
      _subscribe();
    }
  }

  @override
  void dispose() {
    _spaceSub?.cancel();
    _categoriesSub?.cancel();
    _peopleSub?.cancel();
    _membersSub?.cancel();
    _planSub?.cancel();
    _sheetTotalsSub?.cancel();
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    super.dispose();
  }

  void _onPageScroll() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page;
    if (page == null) return;
    if ((page - _pageOffset).abs() < 0.001) return;
    setState(() => _pageOffset = page);
  }

  void _subscribe() {
    _spaceSub?.cancel();
    _spaceSub = _spaceRepo.watchSpace(widget.spaceId).listen(
      (space) {
        if (!mounted) return;
        final modules = _orderedModules(space);
        var nextIndex = _activeIndex;
        if (modules.isEmpty) {
          nextIndex = 0;
        } else if (_activeModule != null) {
          final preserved = modules.indexOf(_activeModule!);
          nextIndex = preserved >= 0
              ? preserved
              : nextIndex.clamp(0, modules.length - 1);
        } else {
          nextIndex = nextIndex.clamp(0, modules.length - 1);
        }
        final nextModule = modules.isNotEmpty ? modules[nextIndex] : null;
        final needsPageSync = nextIndex != _activeIndex ||
            (_pageController.hasClients &&
                (_pageController.page?.round() ?? nextIndex) != nextIndex);

        final hasSheet = modules.contains(SpaceModule.sheet);
        if (hasSheet && space != null) {
          if (_sheetTotalsSpaceId != space.id) {
            _syncSheetTotalsSubscription(space.id);
          }
        } else if (_sheetTotalsSub != null || _sheetTotals != null) {
          _sheetTotalsSub?.cancel();
          _sheetTotalsSub = null;
          _sheetTotalsSpaceId = null;
          _sheetTotals = null;
        }

        setState(() {
          _space = space;
          _loadingSpace = false;
          _spaceError = null;
          _activeIndex = nextIndex;
          _activeModule = nextModule;
          if (needsPageSync) {
            _pageOffset = nextIndex.toDouble();
          }
        });

        if (needsPageSync && modules.length > 1) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_pageController.hasClients) return;
            if ((_pageController.page?.round() ?? -1) != _activeIndex) {
              _pageController.jumpToPage(_activeIndex);
            }
          });
        }
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _loadingSpace = false;
          _spaceError = error;
        });
      },
    );

    _categoriesSub?.cancel();
    _categoriesSub = _categoryRepo.watchCategories().listen(
      (categories) {
        if (!mounted) return;
        setState(() {
          _categoriesById = {for (final c in categories) c.id: c};
        });
      },
      onError: (_) {},
    );

    _peopleSub?.cancel();
    _peopleSub = _personRepo.watchPeople().listen(
      (people) {
        if (!mounted) return;
        setState(() {
          _peopleById = {for (final p in people) p.id: p};
          _personNames = {for (final p in people) p.id: p.name};
        });
      },
      onError: (_) {},
    );

    _membersSub?.cancel();
    _membersSub = _spaceRepo.watchSpaceMembers(widget.spaceId).listen(
      (members) {
        if (!mounted) return;
        setState(() {
          _members = members;
        });
      },
      onError: (_) {},
    );

    _planSub?.cancel();
    _planSub = _planRepo.watchPlanItems(widget.spaceId).listen(
      (items) {
        if (!mounted) return;
        var nextPosition = 0;
        final actualById = <String, int>{};
        for (final entry in items) {
          actualById[entry.item.id] = entry.actualMinor;
          final candidate = entry.item.position + 1;
          if (candidate > nextPosition) {
            nextPosition = candidate;
          }
        }
        setState(() {
          _planActualById = actualById;
          _nextPlanPosition = nextPosition;
        });
      },
      onError: (_) {},
    );
  }

  void _syncSheetTotalsSubscription(String spaceId) {
    _sheetTotalsSub?.cancel();
    _sheetTotalsSpaceId = spaceId;
    _sheetTotals = null;
    _sheetTotalsSub = _sheetRepo.watchSheetTotals(spaceId).listen(
      (totals) {
        if (!mounted) return;
        setState(() => _sheetTotals = totals);
      },
      onError: (_) {},
    );
  }

  List<SpaceModule> _orderedModules(Space? space) {
    if (space == null) return const [];
    final enabled = space.enabledModules.isNotEmpty
        ? space.enabledModules
        : space.kind.defaultModules;
    final order = switch (space.kind) {
      SpaceKind.plan => _planModuleOrder,
      SpaceKind.collection => _collectionModuleOrder,
      _ => _canonicalModuleOrder,
    };
    final ordered = [
      for (final module in order)
        if (enabled.contains(module)) module,
    ];
    return ordered.isEmpty ? const [SpaceModule.activity] : ordered;
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _selectModule(
    List<SpaceModule> modules,
    SpaceModule module,
  ) async {
    final targetIndex = modules.indexOf(module);
    if (targetIndex < 0) return;

    if (_activeModule == SpaceModule.sheet && module != SpaceModule.sheet) {
      await _sheetTabController.flushPendingWrites();
      if (!mounted) return;
    }

    setState(() {
      _activeIndex = targetIndex;
      _activeModule = module;
    });
    if (_pageController.hasClients) {
      final duration = AppMotion.effective(context, AppMotion.standard);
      if (duration == Duration.zero) {
        _pageController.jumpToPage(targetIndex);
      } else {
        _pageController.animateToPage(
          targetIndex,
          duration: duration,
          curve: AppMotion.easeOut,
        );
      }
    }
  }

  Future<void> _toggleLock(Space space) async {
    if (_togglingLock) return;
    _togglingLock = true;
    AppHaptics.selection();
    try {
      if (!space.isLocked) {
        await _sheetTabController.flushPendingWrites();
      }
      await _spaceRepo.setLocked(space.id, !space.isLocked);
    } catch (_) {
      _showSnackBar('Could not update lock state.');
    } finally {
      _togglingLock = false;
    }
  }

  Future<bool?> _openQuickAdd({
    required Space space,
    TransactionWithDetails? existing,
    TransactionType? initialType,
    String? initialPlanItemId,
    String? initialPlanItemTitle,
    String? initialTitle,
    int? initialAmountMinor,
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
        initialSpaceId: existing == null ? space.id : null,
        existing: existing,
        initialType: initialType,
        initialPlanItemId: initialPlanItemId,
        initialPlanItemTitle: initialPlanItemTitle,
        initialTitle: initialTitle,
        initialAmountMinor: initialAmountMinor,
        initialCurrencyCode: space.currencyCode,
        initialCategoryId: initialCategoryId,
        initialNote: initialNote,
        spaceRepository: _spaceRepo,
        personRepository: _personRepo,
        categoryRepository: _categoryRepo,
        transactionRepository: _transactionRepo,
        preferencesRepository: _prefsRepo,
      ),
    );
  }

  Rect? _menuShareOrigin() {
    final renderObject = _menuButtonKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    return null;
  }

  Future<void> _exportCsv(Space space, SpaceModule activeModule) async {
    if (_exporting) return;
    final origin = _menuShareOrigin();
    _exporting = true;
    try {
      final slug = sanitizeFileSlug(space.title, fallback: 'space');
      final trimZeroDecimals = _prefsRepo.getTrimZeroDecimals();
      if (activeModule == SpaceModule.sheet) {
        await _sheetTabController.flushPendingWrites();
        if (!mounted) return;
        final data = await _sheetRepo.watchSheet(space.id).first;
        if (!mounted) return;
        final csv = CsvExporter.exportSheetToCsv(
          space: space,
          data: data,
          peopleById: _peopleById,
          trimZeroDecimals: trimZeroDecimals,
        );
        final fileName = generateBackupFileName(
          prefix: '${slug}_sheet',
          extension: 'csv',
        );
        await _shareFile(
          content: csv,
          fileName: fileName,
          subject: '${space.title} sheet',
          sharePositionOrigin: origin,
        );
      } else if (activeModule == SpaceModule.activity) {
        final transactions =
            await _transactionRepo.watchSpaceTransactions(space.id).first;
        if (!mounted) return;
        final csv = CsvExporter.exportActivityToCsv(
          space: space,
          transactions: transactions,
          categoriesById: _categoriesById,
          personNames: _personNames,
          trimZeroDecimals: trimZeroDecimals,
        );
        final fileName = generateBackupFileName(
          prefix: '${slug}_activity',
          extension: 'csv',
        );
        await _shareFile(
          content: csv,
          fileName: fileName,
          subject: '${space.title} activity',
          sharePositionOrigin: origin,
        );
      }
      if (!mounted) return;
      AppHaptics.selection();
    } catch (_) {
      _showSnackBar('Could not export CSV.');
    } finally {
      _exporting = false;
    }
  }

  Future<void> _exportSpaceJson(Space space, SpaceModule activeModule) async {
    if (_exporting) return;
    final backupRepo =
        _backupRepo ??
        (sl.isRegistered<BackupRepository>() ? sl<BackupRepository>() : null);
    if (backupRepo == null) {
      _showSnackBar('Backup export is unavailable.');
      return;
    }
    final origin = _menuShareOrigin();
    _exporting = true;
    try {
      if (activeModule == SpaceModule.sheet) {
        await _sheetTabController.flushPendingWrites();
        if (!mounted) return;
      }
      final snapshot = await backupRepo.exportSnapshot(spaceIds: [space.id]);
      if (!mounted) return;
      final json = const JsonEncoder.withIndent('  ').convert(snapshot.toJson());
      final fileName = generateBackupFileName(
        prefix: sanitizeFileSlug(space.title, fallback: 'space'),
        extension: 'json',
      );
      await _shareFile(
        content: json,
        fileName: fileName,
        subject: '${space.title} backup',
        sharePositionOrigin: origin,
      );
      if (!mounted) return;
      AppHaptics.selection();
    } catch (_) {
      _showSnackBar('Could not export space JSON.');
    } finally {
      _exporting = false;
    }
  }

  Future<void> _handleMenuAction(
    Space space,
    SpaceModule activeModule,
    _SpaceMenuAction action,
  ) async {
    switch (action) {
      case _SpaceMenuAction.edit:
        if (activeModule == SpaceModule.sheet) {
          await _sheetTabController.flushPendingWrites();
          if (!mounted) return;
        }
        await showCreateSpaceSheet(
          context,
          existing: space,
          spaceRepository: _spaceRepo,
          personRepository: _personRepo,
          sheetRepository: _sheetRepo,
          preferencesRepository: _prefsRepo,
        );
      case _SpaceMenuAction.addColumn:
        await _sheetTabController.openAddColumn();
      case _SpaceMenuAction.addToPool:
        await _openQuickAdd(
          space: space,
          initialType: TransactionType.poolIn,
        );
      case _SpaceMenuAction.spendFromPool:
        await _openQuickAdd(
          space: space,
          initialType: TransactionType.poolOut,
        );
      case _SpaceMenuAction.exportCsv:
        await _exportCsv(space, activeModule);
      case _SpaceMenuAction.exportSpaceJson:
        await _exportSpaceJson(space, activeModule);
      case _SpaceMenuAction.pin:
        AppHaptics.selection();
        try {
          await _spaceRepo.setPinned(space.id, !space.isPinned);
        } catch (_) {
          _showSnackBar('Could not update pin state.');
        }
      case _SpaceMenuAction.archive:
        AppHaptics.selection();
        try {
          if (activeModule == SpaceModule.sheet) {
            await _sheetTabController.flushPendingWrites();
          }
          await _spaceRepo.setArchived(space.id, !space.isArchived);
        } catch (_) {
          _showSnackBar('Could not update archive state.');
        }
    }
  }

  Widget? _buildFab(Space space, SpaceModule activeModule) {
    if (space.isLocked || space.isArchived) return null;
    final trimZeroDecimals = _prefsRepo.getTrimZeroDecimals();

    return switch (activeModule) {
      SpaceModule.activity || SpaceModule.balances => FloatingActionButton(
          onPressed: () => _openQuickAdd(space: space),
          tooltip: 'Add expense',
          child: const Icon(Icons.add_rounded),
        ),
      SpaceModule.budgets => FloatingActionButton(
          onPressed: () => showBudgetFormSheet(
            context,
            space: space,
            categoriesById: _categoriesById,
            currentMonthKey: _budgetMonthKey,
            budgetRepo: _budgetRepo,
            trimZeroDecimals: trimZeroDecimals,
          ),
          tooltip: 'Add budget',
          child: const Icon(Icons.add_rounded),
        ),
      SpaceModule.plan => FloatingActionButton(
          onPressed: () => showPlanItemSheet(
            context,
            space: space,
            categories: _categoriesById.values.toList(growable: false),
            members: _members,
            planRepo: _planRepo,
            nextPosition: _nextPlanPosition,
            trimZeroDecimals: trimZeroDecimals,
          ),
          tooltip: 'Add plan item',
          child: const Icon(Icons.add_rounded),
        ),
      SpaceModule.sheet => FloatingActionButton(
          onPressed: () => unawaited(_sheetTabController.openAddRow()),
          tooltip: 'Add row',
          child: const Icon(Icons.add_rounded),
        ),
      SpaceModule.insights || SpaceModule.statements => null,
    };
  }

  bool _shouldUseScrollableModuleStrip(
    BuildContext context,
    List<SpaceModule> modules,
    double maxWidth,
  ) {
    if (modules.length > 3) return true;
    final availablePerSegment =
        (maxWidth - AppSpacing.lg * 2 - 6) / modules.length;
    if (availablePerSegment <= 0) return true;

    final baseStyle = Theme.of(context).textTheme.labelMedium ??
        const TextStyle(fontSize: 12);
    final labelStyle = baseStyle.copyWith(fontWeight: FontWeight.w600);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);

    for (final module in modules) {
      final painter = TextPainter(
        text: TextSpan(text: module.label, style: labelStyle),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      final requiredWidth = painter.width + AppSpacing.sm * 2 + 8;
      painter.dispose();
      if (requiredWidth > availablePerSegment) {
        return true;
      }
    }
    return false;
  }

  Widget _buildModuleBody(
    Space space,
    SpaceModule module,
    bool trimZeroDecimals,
  ) {
    return switch (module) {
      SpaceModule.activity => ActivityTab(
          space: space,
          categoriesById: _categoriesById,
          personNames: _personNames,
          transactionRepo: _transactionRepo,
          selfPersonId: _selfPersonId,
          sheetCollectedMinor: _sheetTotals?.grandTotalMinor ?? 0,
          trimZeroDecimals: trimZeroDecimals,
          onOpenQuickAdd: (space.isLocked || space.isArchived)
              ? null
              : (existing) => _openQuickAdd(
                    space: space,
                    existing: existing,
                  ),
        ),
      SpaceModule.budgets => BudgetsTab(
          space: space,
          categoriesById: _categoriesById,
          budgetRepo: _budgetRepo,
          trimZeroDecimals: trimZeroDecimals,
          initialMonthKey: _budgetMonthKey,
          onMonthKeyChanged: (monthKey) {
            _budgetMonthKey = monthKey;
          },
        ),
      SpaceModule.insights => InsightsTab(
          space: space,
          categoriesById: _categoriesById,
          transactionRepo: _transactionRepo,
          trimZeroDecimals: trimZeroDecimals,
        ),
      SpaceModule.balances => BalancesTab(
          space: space,
          peopleById: _peopleById,
          categoriesById: _categoriesById,
          members: _members,
          settlementRepo: _settlementRepo,
          transactionRepo: _transactionRepo,
          selfPersonId: _selfPersonId,
          sheetCollectedMinor: _sheetTotals?.grandTotalMinor ?? 0,
          trimZeroDecimals: trimZeroDecimals,
          onAddPoolTransaction: space.isArchived
              ? null
              : (type) async {
                  await _openQuickAdd(space: space, initialType: type);
                },
        ),
      SpaceModule.statements => MemberStatementView(
          space: space,
          peopleById: _peopleById,
          members: _members,
          categoriesById: _categoriesById,
          transactionRepo: _transactionRepo,
          settlementRepo: _settlementRepo,
          selfPersonId: _selfPersonId,
          trimZeroDecimals: trimZeroDecimals,
        ),
      SpaceModule.plan => PlanTab(
          space: space,
          categoriesById: _categoriesById,
          peopleById: _peopleById,
          members: _members,
          planRepo: _planRepo,
          trimZeroDecimals: trimZeroDecimals,
          onRecordExpense: space.isArchived
              ? null
              : (item, {required fromPool}) {
                  final actualMinor = _planActualById[item.id] ?? 0;
                  final remainingMinor = item.estimatedMinor > 0
                      ? (item.estimatedMinor - actualMinor)
                          .clamp(0, item.estimatedMinor)
                      : 0;
                  return _openQuickAdd(
                    space: space,
                    initialType: fromPool
                        ? TransactionType.poolOut
                        : TransactionType.expense,
                    initialPlanItemId: item.id,
                    initialPlanItemTitle: item.title,
                    initialTitle: item.title,
                    initialAmountMinor:
                        remainingMinor > 0 ? remainingMinor : null,
                    initialCategoryId: item.categoryId,
                    initialNote: item.note,
                  );
                },
        ),
      SpaceModule.sheet => SheetTab(
          space: space,
          peopleById: _peopleById,
          people: _peopleById.values.toList(growable: false),
          sheetRepo: _sheetRepo,
          transactionRepo: _transactionRepo,
          trimZeroDecimals: trimZeroDecimals,
          controller: _sheetTabController,
          onAddPoolExpense: (space.isLocked || space.isArchived)
              ? null
              : () {
                  unawaited(
                    _openQuickAdd(
                      space: space,
                      initialType: TransactionType.poolOut,
                    ),
                  );
                },
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final trimZeroDecimals = _prefsRepo.getTrimZeroDecimals();

    if (_loadingSpace) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: palette.accent,
          ),
        ),
      );
    }

    if (_spaceError != null) {
      return Scaffold(
        appBar: AppBar(),
        body: ErrorRecoveryView(
          title: 'Could not load space',
          message: 'Try again in a moment.',
          onRetry: () {
            setState(() {
              _loadingSpace = true;
              _spaceError = null;
            });
            _subscribe();
          },
        ),
      );
    }

    final space = _space;
    if (space == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyStateView(
          icon: Icons.folder_off_outlined,
          title: 'Space not found',
          message: 'This space may have been deleted.',
        ),
      );
    }

    final modules = _orderedModules(space);
    final safeIndex = _activeIndex.clamp(0, modules.length - 1);
    final activeModule = modules[safeIndex];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          space.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: space.isLocked ? 'Unlock space' : 'Lock space',
            onPressed: () => _toggleLock(space),
            icon: AnimatedSwitcher(
              duration: AppMotion.effective(context, AppMotion.fast),
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: animation,
                child: FadeTransition(
                  opacity: animation,
                  child: child,
                ),
              ),
              child: Icon(
                space.isLocked
                    ? Icons.lock_rounded
                    : Icons.lock_open_rounded,
                key: ValueKey(space.isLocked),
                color: space.isLocked
                    ? palette.planned
                    : palette.inkSecondary,
              ),
            ),
          ),
          PopupMenuButton<_SpaceMenuAction>(
            key: _menuButtonKey,
            tooltip: 'Space options',
            onSelected: (action) =>
                _handleMenuAction(space, activeModule, action),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: _SpaceMenuAction.edit,
                child: Text('Edit space'),
              ),
              if (activeModule == SpaceModule.sheet &&
                  !space.isLocked &&
                  !space.isArchived)
                const PopupMenuItem(
                  value: _SpaceMenuAction.addColumn,
                  child: Text('Add column'),
                ),
              if (space.kind != SpaceKind.personal &&
                  !space.isLocked &&
                  !space.isArchived) ...[
                const PopupMenuItem(
                  value: _SpaceMenuAction.addToPool,
                  child: Text('Add to pool'),
                ),
                const PopupMenuItem(
                  value: _SpaceMenuAction.spendFromPool,
                  child: Text('Spend from pool'),
                ),
              ],
              if (activeModule == SpaceModule.sheet ||
                  activeModule == SpaceModule.activity)
                const PopupMenuItem(
                  value: _SpaceMenuAction.exportCsv,
                  child: Text('Export CSV'),
                ),
              const PopupMenuItem(
                value: _SpaceMenuAction.exportSpaceJson,
                child: Text('Export space JSON'),
              ),
              PopupMenuItem(
                value: _SpaceMenuAction.pin,
                child: Text(space.isPinned ? 'Unpin' : 'Pin'),
              ),
              if (!space.isDefaultPersonal)
                PopupMenuItem(
                  value: _SpaceMenuAction.archive,
                  child: Text(space.isArchived ? 'Unarchive' : 'Archive'),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (space.isArchived)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surfaceRaised,
                  borderRadius: AppRadii.mdBorder,
                  border: Border.all(color: palette.hairline),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs + 2,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.archive_outlined,
                        size: 16,
                        color: palette.inkSecondary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'This space is archived (read-only)',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: palette.inkPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => unawaited(
                          _handleMenuAction(
                            space,
                            activeModule,
                            _SpaceMenuAction.archive,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                          ),
                        ),
                        child: const Text('Unarchive'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (space.isLocked)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.plannedSubtle,
                  borderRadius: AppRadii.mdBorder,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm + 2,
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
                          'Locked. Unlock to add or edit entries.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: palette.inkPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (modules.length > 1)
            LayoutBuilder(
              builder: (context, constraints) {
                if (_shouldUseScrollableModuleStrip(
                  context,
                  modules,
                  constraints.maxWidth,
                )) {
                  return _ScrollableModuleStrip(
                    modules: modules,
                    activeModule: activeModule,
                    onSelect: (module) =>
                        unawaited(_selectModule(modules, module)),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.xs,
                  ),
                  child: SlidingSegmentedControl<SpaceModule>(
                    options: [
                      for (final module in modules)
                        SegmentOption(value: module, label: module.label),
                    ],
                    selected: activeModule,
                    pageOffset: _pageOffset.clamp(
                      0.0,
                      (modules.length - 1).toDouble(),
                    ),
                    onChanged: (module) =>
                        unawaited(_selectModule(modules, module)),
                  ),
                );
              },
            ),
          Expanded(
            child: modules.length == 1
                ? _buildModuleBody(space, modules.first, trimZeroDecimals)
                : PageView.builder(
                    key: ValueKey(widget.spaceId),
                    controller: _pageController,
                    itemCount: modules.length,
                    onPageChanged: (index) {
                      if (_activeModule == SpaceModule.sheet &&
                          modules[index] != SpaceModule.sheet) {
                        unawaited(_sheetTabController.flushPendingWrites());
                      }
                      setState(() {
                        _activeIndex = index;
                        _activeModule = modules[index];
                      });
                    },
                    itemBuilder: (context, index) => _buildModuleBody(
                      space,
                      modules[index],
                      trimZeroDecimals,
                    ),
                  ),
          ),
        ],
      ),
      floatingActionButton: _buildFab(space, activeModule),
    );
  }
}

class _ScrollableModuleStrip extends StatefulWidget {
  final List<SpaceModule> modules;
  final SpaceModule activeModule;
  final ValueChanged<SpaceModule> onSelect;

  const _ScrollableModuleStrip({
    required this.modules,
    required this.activeModule,
    required this.onSelect,
  });

  @override
  State<_ScrollableModuleStrip> createState() => _ScrollableModuleStripState();
}

class _ScrollableModuleStripState extends State<_ScrollableModuleStrip> {
  final Map<SpaceModule, GlobalKey> _chipKeys = <SpaceModule, GlobalKey>{};

  GlobalKey _keyFor(SpaceModule module) =>
      _chipKeys.putIfAbsent(module, GlobalKey.new);

  @override
  void didUpdateWidget(covariant _ScrollableModuleStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeModule != widget.activeModule) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final targetContext = _chipKeys[widget.activeModule]?.currentContext;
        if (targetContext == null) return;
        Scrollable.ensureVisible(
          targetContext,
          duration: AppMotion.effective(context, AppMotion.standard),
          curve: AppMotion.easeOut,
          alignment: 0.5,
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.xs,
        ),
        child: Row(
          children: [
            for (var i = 0; i < widget.modules.length; i++) ...[
              if (i > 0) const SizedBox(width: AppSpacing.xs + 2),
              Builder(
                builder: (context) {
                  final module = widget.modules[i];
                  final isActive = module == widget.activeModule;
                  return Semantics(
                    key: _keyFor(module),
                    selected: isActive,
                    button: true,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          AppHaptics.selection();
                          widget.onSelect(module);
                        },
                        borderRadius: AppRadii.pillBorder,
                        child: AnimatedContainer(
                          duration: AppMotion.effective(context, AppMotion.fast),
                          curve: AppMotion.easeOut,
                          constraints: const BoxConstraints(minHeight: 38),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.xs + 2,
                          ),
                          decoration: BoxDecoration(
                            color: isActive
                                ? palette.accentSubtle
                                : palette.surface,
                            borderRadius: AppRadii.pillBorder,
                            border: Border.all(
                              color: isActive
                                  ? palette.accent
                                  : palette.hairline,
                              width: isActive ? 1.2 : 1.0,
                            ),
                          ),
                          child: Text(
                            module.label,
                            maxLines: 1,
                            softWrap: false,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: isActive
                                  ? palette.accent
                                  : palette.inkSecondary,
                              fontWeight:
                                  isActive ? FontWeight.w600 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
