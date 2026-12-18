import 'dart:async';

import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/event_repository.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/event_detail/pages/event_detail_page.dart';
import 'package:collections/features/quick_add/quick_add.dart';
import 'package:collections/features/spaces/spaces.dart';
import 'package:flutter/material.dart';

import '../activity/activity_tab.dart';
import '../budgets/budgets_tab.dart';
import '../insights/insights_tab.dart';

enum _SpaceMenuAction { edit, pin, archive }

/// Unified detail host page that renders a [Space]'s enabled modules.
class SpaceDetailPage extends StatefulWidget {
  final String spaceId;
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final BudgetRepository? budgetRepository;
  final CategoryRepository? categoryRepository;
  final PersonRepository? personRepository;
  final PreferencesRepository? preferencesRepository;
  final EventRepository? eventRepository;

  const SpaceDetailPage({
    super.key,
    required this.spaceId,
    this.spaceRepository,
    this.transactionRepository,
    this.budgetRepository,
    this.categoryRepository,
    this.personRepository,
    this.preferencesRepository,
    this.eventRepository,
  });

  @override
  State<SpaceDetailPage> createState() => _SpaceDetailPageState();
}

class _SpaceDetailPageState extends State<SpaceDetailPage> {
  static const List<SpaceModule> _canonicalModuleOrder = [
    SpaceModule.activity,
    SpaceModule.balances,
    SpaceModule.sheet,
    SpaceModule.plan,
    SpaceModule.budgets,
    SpaceModule.insights,
  ];

  late final SpaceRepository _spaceRepo;
  late final TransactionRepository _transactionRepo;
  late final BudgetRepository _budgetRepo;
  late final CategoryRepository _categoryRepo;
  late final PersonRepository _personRepo;
  late final PreferencesRepository _prefsRepo;
  late final EventRepository _eventRepo;

  final PageController _pageController = PageController();
  double _pageOffset = 0;
  int _activeIndex = 0;
  String _budgetMonthKey = currentMonthKey();

  StreamSubscription<Space?>? _spaceSub;
  StreamSubscription<List<Category>>? _categoriesSub;
  StreamSubscription<List<Person>>? _peopleSub;

  Space? _space;
  bool _loadingSpace = true;
  Object? _spaceError;
  Map<String, Category> _categoriesById = const {};
  Map<String, String> _personNames = const {};

  @override
  void initState() {
    super.initState();
    _spaceRepo = widget.spaceRepository ?? sl<SpaceRepository>();
    _transactionRepo =
        widget.transactionRepository ?? sl<TransactionRepository>();
    _budgetRepo = widget.budgetRepository ?? sl<BudgetRepository>();
    _categoryRepo = widget.categoryRepository ?? sl<CategoryRepository>();
    _personRepo = widget.personRepository ?? sl<PersonRepository>();
    _prefsRepo = widget.preferencesRepository ?? sl<PreferencesRepository>();
    _eventRepo = widget.eventRepository ?? sl<EventRepository>();

    _pageController.addListener(_onPageScroll);
    _subscribe();
  }

  @override
  void dispose() {
    _spaceSub?.cancel();
    _categoriesSub?.cancel();
    _peopleSub?.cancel();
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
        setState(() {
          _space = space;
          _loadingSpace = false;
          _spaceError = null;
          final modules = _orderedModules(space);
          if (_activeIndex >= modules.length) {
            _activeIndex = modules.isEmpty ? 0 : modules.length - 1;
            _pageOffset = _activeIndex.toDouble();
          }
        });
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
          _personNames = {for (final p in people) p.id: p.name};
        });
      },
      onError: (_) {},
    );
  }

  List<SpaceModule> _orderedModules(Space? space) {
    if (space == null) return const [];
    final enabled = space.enabledModules.isNotEmpty
        ? space.enabledModules
        : space.kind.defaultModules;
    final ordered = [
      for (final module in _canonicalModuleOrder)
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

  void _selectModule(List<SpaceModule> modules, SpaceModule module) {
    final targetIndex = modules.indexOf(module);
    if (targetIndex < 0) return;

    setState(() => _activeIndex = targetIndex);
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
    AppHaptics.selection();
    try {
      await _spaceRepo.setLocked(space.id, !space.isLocked);
    } catch (_) {
      _showSnackBar('Could not update lock state.');
    }
  }

  Future<void> _handleMenuAction(Space space, _SpaceMenuAction action) async {
    switch (action) {
      case _SpaceMenuAction.edit:
        await showCreateSpaceSheet(
          context,
          existing: space,
          spaceRepository: _spaceRepo,
          personRepository: _personRepo,
          preferencesRepository: _prefsRepo,
        );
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
          await _spaceRepo.setArchived(space.id, !space.isArchived);
        } catch (_) {
          _showSnackBar('Could not update archive state.');
        }
    }
  }

  Future<void> _openLegacySheet(Space space) async {
    try {
      final event = await _eventRepo.getEventById(space.id);
      if (!mounted) return;
      if (event == null) {
        _showSnackBar('No current sheet found for this space.');
        return;
      }
      await Navigator.of(context).push(
        SharedAxisRoute<void>(
          builder: (_) => EventDetailPage(eventId: event.id),
        ),
      );
    } catch (_) {
      _showSnackBar('Could not open the current sheet.');
    }
  }

  Widget? _buildFab(Space space, SpaceModule activeModule) {
    if (space.isLocked) return null;

    return switch (activeModule) {
      SpaceModule.activity => FloatingActionButton(
          onPressed: () => showQuickAddExpenseSheet(
            context,
            initialSpaceId: space.id,
          ),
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
          ),
          tooltip: 'Add budget',
          child: const Icon(Icons.add_rounded),
        ),
      SpaceModule.insights ||
      SpaceModule.balances ||
      SpaceModule.plan ||
      SpaceModule.sheet =>
        null,
    };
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
          trimZeroDecimals: trimZeroDecimals,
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
      SpaceModule.balances => const EmptyStateView(
          icon: Icons.balance_rounded,
          title: 'Balances and smart settlements',
          message: 'Simplified debt transfers arrive in Phase 4.',
        ),
      SpaceModule.plan => const EmptyStateView(
          icon: Icons.checklist_rounded,
          title: 'Shared plan',
          message: 'Estimate and track planned items in Phase 4.',
        ),
      SpaceModule.sheet => EmptyStateView(
          icon: Icons.table_chart_outlined,
          title: 'Collection sheet',
          message:
              'The upgraded inline sheet arrives in Phase 5. You can open the current sheet now.',
          actionLabel: 'Open current sheet',
          onAction: () => _openLegacySheet(space),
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
            tooltip: 'Space options',
            onSelected: (action) => _handleMenuAction(space, action),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: _SpaceMenuAction.edit,
                child: Text('Edit space'),
              ),
              PopupMenuItem(
                value: _SpaceMenuAction.pin,
                child: Text(space.isPinned ? 'Unpin' : 'Pin'),
              ),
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
                            color: palette.planned,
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
            Padding(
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
                pageOffset: _pageOffset.clamp(0.0, (modules.length - 1).toDouble()),
                onChanged: (module) => _selectModule(modules, module),
              ),
            ),
          Expanded(
            child: modules.length == 1
                ? _buildModuleBody(space, modules.first, trimZeroDecimals)
                : PageView.builder(
                    controller: _pageController,
                    itemCount: modules.length,
                    onPageChanged: (index) {
                      setState(() => _activeIndex = index);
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
