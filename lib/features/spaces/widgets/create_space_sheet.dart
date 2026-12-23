import 'dart:async';
import 'dart:math' as math;

import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';

/// Opens [CreateSpaceSheet] as a modal bottom sheet and returns the saved
/// [Space], or `null` if dismissed.
Future<Space?> showCreateSpaceSheet(
  BuildContext context, {
  Space? existing,
  SpaceRepository? spaceRepository,
  PersonRepository? personRepository,
  SheetRepository? sheetRepository,
  PreferencesRepository? preferencesRepository,
}) {
  return showModalBottomSheet<Space>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => CreateSpaceSheet(
      existing: existing,
      spaceRepository: spaceRepository,
      personRepository: personRepository,
      sheetRepository: sheetRepository,
      preferencesRepository: preferencesRepository,
    ),
  );
}

/// Modal form sheet for creating a new [Space] or editing an existing one.
class CreateSpaceSheet extends StatefulWidget {
  final Space? existing;
  final SpaceRepository? spaceRepository;
  final PersonRepository? personRepository;
  final SheetRepository? sheetRepository;
  final PreferencesRepository? preferencesRepository;

  const CreateSpaceSheet({
    super.key,
    this.existing,
    this.spaceRepository,
    this.personRepository,
    this.sheetRepository,
    this.preferencesRepository,
  });

  @override
  State<CreateSpaceSheet> createState() => _CreateSpaceSheetState();
}

class _CreateSpaceSheetState extends State<CreateSpaceSheet> {
  static const List<String> _baseCurrencies = [
    'INR',
    'USD',
    'EUR',
    'GBP',
    'JPY',
  ];

  late final SpaceRepository _spaceRepo;
  late final PersonRepository _personRepo;
  late final SheetRepository _sheetRepo;
  late final PreferencesRepository _prefsRepo;

  late final TextEditingController _titleController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _targetController;
  late final TextEditingController _perMemberTargetController;

  final FocusNode _titleFocusNode = FocusNode();
  final FocusNode _descriptionFocusNode = FocusNode();
  final FocusNode _targetFocusNode = FocusNode();
  final FocusNode _perMemberFocusNode = FocusNode();

  late SpaceKind _kind;
  late String _currencyCode;
  late String _iconKey;
  late String _colorKey;
  late Set<SpaceModule> _enabledModules;

  StreamSubscription<List<Person>>? _peopleSub;
  List<Person> _people = const [];
  final Set<String> _selectedMemberIds = {};

  bool _saving = false;
  bool _hasMonetaryData = false;
  Space? _createdSpace;
  String? _titleError;
  String? _targetError;
  String? _perMemberError;
  String? _submitError;

  bool get _isEditing => widget.existing != null;
  bool get _kindLocked => widget.existing?.isDefaultPersonal == true;
  bool get _currencyLocked => _isEditing && _hasMonetaryData;

  @override
  void initState() {
    super.initState();
    _spaceRepo = widget.spaceRepository ?? sl<SpaceRepository>();
    _personRepo = widget.personRepository ?? sl<PersonRepository>();
    _sheetRepo = widget.sheetRepository ?? sl<SheetRepository>();
    _prefsRepo = widget.preferencesRepository ?? sl<PreferencesRepository>();

    final existing = widget.existing;
    if (existing != null) {
      _kind = existing.kind;
      _currencyCode = existing.currencyCode.toUpperCase();
      _iconKey = existing.iconKey.isNotEmpty
          ? existing.iconKey
          : existing.kind.defaultIconKey;
      _colorKey = existing.colorKey.isNotEmpty
          ? existing.colorKey
          : SpaceTint.canonicalKeys.first;
      _enabledModules = existing.enabledModules.isNotEmpty
          ? {...existing.enabledModules}
          : {...existing.kind.defaultModules};
    } else {
      _kind = SpaceKind.split;
      _currencyCode = _prefsRepo.getDefaultCurrencyCode().toUpperCase();
      _iconKey = _kind.defaultIconKey;
      _colorKey = SpaceTint.canonicalKeys.first;
      _enabledModules = {..._kind.defaultModules};
    }

    _titleController = TextEditingController(text: existing?.title ?? '');
    _descriptionController =
        TextEditingController(text: existing?.description ?? '');
    _targetController = TextEditingController(
      text: _formatMinorForInput(existing?.targetMinor, _currencyCode),
    );
    _perMemberTargetController = TextEditingController(
      text: _formatMinorForInput(existing?.perMemberTargetMinor, _currencyCode),
    );

    if (!_isEditing) {
      _peopleSub = _personRepo.watchPeople().listen(
        (people) {
          if (!mounted) return;
          setState(() => _people = people);
        },
        onError: (_) {},
      );
    } else if (existing != null) {
      unawaited(_checkMonetaryData(existing.id));
    }
  }

  Future<void> _checkMonetaryData(String spaceId) async {
    try {
      final hasData = await _spaceRepo.hasMonetaryData(spaceId);
      if (!mounted) return;
      if (hasData != _hasMonetaryData) {
        setState(() => _hasMonetaryData = hasData);
      }
    } catch (_) {
      // Best-effort check; server/repo validation still guards currency changes.
    }
  }

  @override
  void dispose() {
    _peopleSub?.cancel();
    _titleController.dispose();
    _descriptionController.dispose();
    _targetController.dispose();
    _perMemberTargetController.dispose();
    _titleFocusNode.dispose();
    _descriptionFocusNode.dispose();
    _targetFocusNode.dispose();
    _perMemberFocusNode.dispose();
    super.dispose();
  }

  List<String> get _currencies {
    if (_baseCurrencies.contains(_currencyCode)) {
      return _baseCurrencies;
    }
    return [_currencyCode, ..._baseCurrencies];
  }

  static int _pow10(int exponent) {
    var result = 1;
    for (var i = 0; i < exponent; i++) {
      result *= 10;
    }
    return result;
  }

  static String _formatMinorForInput(int? minor, String currencyCode) {
    if (minor == null) return '';
    final digits = CurrencyInfo.of(currencyCode).decimalDigits;
    if (digits == 0) return minor.toString();
    final divisor = _pow10(digits);
    if (minor % divisor == 0) {
      return (minor ~/ divisor).toString();
    }
    return (minor / divisor).toStringAsFixed(digits);
  }

  void _selectKind(SpaceKind kind) {
    if (_kindLocked || _kind == kind) return;
    AppHaptics.selection();
    setState(() {
      _kind = kind;
      if (!_isEditing) {
        _enabledModules = {...kind.defaultModules};
        _iconKey = kind.defaultIconKey;
      }
      _targetError = null;
      _perMemberError = null;
      _submitError = null;
    });
  }

  void _toggleModule(SpaceModule module) {
    setState(() {
      if (_enabledModules.contains(module)) {
        if (_enabledModules.length <= 1) return;
        _enabledModules = {..._enabledModules}..remove(module);
      } else {
        _enabledModules = {..._enabledModules, module};
      }
    });
  }

  int? _parseOptionalAmount(
    String raw, {
    required void Function(String?) setError,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      setError(null);
      return null;
    }
    final digits = CurrencyInfo.of(_currencyCode).decimalDigits;
    final parsed = ExpressionParser.evaluateToMinor(
      trimmed,
      decimalDigits: digits,
    );
    if (parsed == null || parsed < 0) {
      setError('Enter a valid amount');
      return null;
    }
    setError(null);
    return parsed;
  }

  Future<void> _save() async {
    if (_saving) return;

    final title = _titleController.text.trim();
    final description = _descriptionController.text.trim();
    final showTarget =
        _kind == SpaceKind.collection || _kind == SpaceKind.plan;
    final showPerMember = _kind == SpaceKind.collection;

    String? titleError;
    String? targetError;
    String? perMemberError;

    if (title.isEmpty) {
      titleError = 'Enter a space name';
    }

    final targetMinor = showTarget
        ? _parseOptionalAmount(
            _targetController.text,
            setError: (e) => targetError = e,
          )
        : null;
    final perMemberMinor = showPerMember
        ? _parseOptionalAmount(
            _perMemberTargetController.text,
            setError: (e) => perMemberError = e,
          )
        : null;

    if (titleError != null || targetError != null || perMemberError != null) {
      setState(() {
        _titleError = titleError;
        _targetError = targetError;
        _perMemberError = perMemberError;
        _submitError = null;
      });
      return;
    }

    setState(() {
      _saving = true;
      _titleError = null;
      _targetError = null;
      _perMemberError = null;
      _submitError = null;
    });

    try {
      final Space saved;
      final existing = widget.existing;
      if (existing != null) {
        final updated = existing.copyWith(
          title: title,
          description: description,
          kind: _kind,
          currencyCode: _currencyCode,
          iconKey: _iconKey,
          colorKey: _colorKey,
          enabledModules: _enabledModules,
          targetMinor: targetMinor,
          perMemberTargetMinor: perMemberMinor,
        );
        saved = await _spaceRepo.updateSpace(updated);
      } else {
        final now = DateTime.now().millisecondsSinceEpoch;
        final space = Space(
          id: '',
          title: title,
          description: description,
          kind: _kind,
          currencyCode: _currencyCode,
          iconKey: _iconKey,
          colorKey: _colorKey,
          targetMinor: targetMinor,
          perMemberTargetMinor: perMemberMinor,
          dateMs: now,
          enabledModules: _enabledModules,
          sync: SyncMetadata.initial(nowMs: now),
        );
        final memberIds = _kind == SpaceKind.personal
            ? const <String>[]
            : _selectedMemberIds.toList();
        final previouslyCreated = _createdSpace;
        if (previouslyCreated != null) {
          saved = await _spaceRepo.updateSpace(
            previouslyCreated.copyWith(
              title: title,
              description: description,
              kind: _kind,
              currencyCode: _currencyCode,
              iconKey: _iconKey,
              colorKey: _colorKey,
              enabledModules: _enabledModules,
              targetMinor: targetMinor,
              perMemberTargetMinor: perMemberMinor,
            ),
          );
        } else {
          saved = await _spaceRepo.createSpace(
            space,
            memberPersonIds: memberIds,
          );
        }
        _createdSpace = saved;
        if (saved.enabledModules.contains(SpaceModule.sheet)) {
          await _sheetRepo.createDefaultColumnsAndRows(saved.id, rowCount: 5);
        }
      }

      AppHaptics.medium();
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = 'This space is locked. Unlock it to save changes.';
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = _isEditing
            ? 'Could not save changes. Please try again.'
            : 'Could not create space. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final bottomPadding =
        math.max(viewInsets.bottom, MediaQuery.paddingOf(context).bottom);
    final showTarget =
        _kind == SpaceKind.collection || _kind == SpaceKind.plan;
    final showPerMember = _kind == SpaceKind.collection;
    final showMembers = !_isEditing && _kind != SpaceKind.personal;
    final otherPeople = _people.where((p) => !p.isSelf).toList();
    final selfPerson = _people.where((p) => p.isSelf).firstOrNull;
    final currencySymbol = CurrencyInfo.of(_currencyCode).symbol;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isEditing ? 'Edit space' : 'New space',
              style: textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.lg),
            _SectionLabel(label: 'Type'),
            if (_kindLocked) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Default Personal space cannot change type',
                style: textTheme.bodySmall?.copyWith(color: palette.inkMuted),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            for (final kind in SpaceKind.values) ...[
              _KindOptionTile(
                kind: kind,
                selected: _kind == kind,
                colorKey: _colorKey,
                enabled: !_kindLocked,
                onTap: _kindLocked ? null : () => _selectKind(kind),
              ),
              if (kind != SpaceKind.values.last)
                const SizedBox(height: AppSpacing.sm),
            ],
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _titleController,
              focusNode: _titleFocusNode,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _descriptionFocusNode.requestFocus(),
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'Goa trip, Durga Puja, Monthly budget',
                errorText: _titleError,
              ),
              onChanged: (_) {
                if (_titleError != null) {
                  setState(() => _titleError = null);
                }
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _descriptionController,
              focusNode: _descriptionFocusNode,
              textCapitalization: TextCapitalization.sentences,
              textInputAction:
                  showTarget ? TextInputAction.next : TextInputAction.done,
              onSubmitted: (_) {
                if (showTarget) {
                  _targetFocusNode.requestFocus();
                } else {
                  _descriptionFocusNode.unfocus();
                  FocusManager.instance.primaryFocus?.unfocus();
                }
              },
              maxLines: 2,
              minLines: 1,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'Optional note',
              ),
            ),
            if (showTarget) ...[
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _targetController,
                focusNode: _targetFocusNode,
                keyboardType: TextInputType.text,
                textInputAction: showPerMember
                    ? TextInputAction.next
                    : TextInputAction.done,
                onSubmitted: (_) {
                  if (showPerMember) {
                    _perMemberFocusNode.requestFocus();
                  } else {
                    _targetFocusNode.unfocus();
                    FocusManager.instance.primaryFocus?.unfocus();
                  }
                },
                decoration: InputDecoration(
                  labelText: _kind == SpaceKind.plan
                      ? 'Estimated budget'
                      : 'Target amount',
                  hintText: 'Optional, supports 500 + 250',
                  prefixText: '$currencySymbol ',
                  errorText: _targetError,
                ),
                onChanged: (_) {
                  if (_targetError != null) {
                    setState(() => _targetError = null);
                  }
                },
              ),
            ],
            if (showPerMember) ...[
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _perMemberTargetController,
                focusNode: _perMemberFocusNode,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  _perMemberFocusNode.unfocus();
                  FocusManager.instance.primaryFocus?.unfocus();
                },
                decoration: InputDecoration(
                  labelText: 'Per-member target',
                  hintText: 'Optional',
                  prefixText: '$currencySymbol ',
                  errorText: _perMemberError,
                ),
                onChanged: (_) {
                  if (_perMemberError != null) {
                    setState(() => _perMemberError = null);
                  }
                },
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            _SectionLabel(label: 'Currency'),
            if (_currencyLocked) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Currency locked after amounts are recorded',
                style: textTheme.bodySmall?.copyWith(color: palette.inkMuted),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final code in _currencies)
                  ChoiceChip(
                    label: Text(code),
                    selected: _currencyCode == code,
                    onSelected: _currencyLocked
                        ? null
                        : (_) {
                            AppHaptics.selection();
                            setState(() => _currencyCode = code);
                          },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _SectionLabel(label: 'Icon'),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final key in AppIcons.spaceIconKeys)
                  _IconOptionTile(
                    iconKey: key,
                    colorKey: _colorKey,
                    selected: _iconKey == key,
                    onTap: () {
                      AppHaptics.selection();
                      setState(() => _iconKey = key);
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _SectionLabel(label: 'Color'),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.sm,
              children: [
                for (final key in SpaceTint.canonicalKeys)
                  _ColorSwatch(
                    colorKey: key,
                    selected: _colorKey == key,
                    onTap: () {
                      AppHaptics.selection();
                      setState(() => _colorKey = key);
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _SectionLabel(label: 'Modules'),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Turn on only the tabs you need for this space. Keep at least one enabled.',
              style: textTheme.bodySmall?.copyWith(color: palette.inkMuted),
            ),
            const SizedBox(height: AppSpacing.sm),
            Material(
              color: palette.surface,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadii.mdBorder,
                side: BorderSide(color: palette.hairline),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < SpaceModule.values.length; i++) ...[
                    _ModuleToggleRow(
                      module: SpaceModule.values[i],
                      enabled: _enabledModules.contains(SpaceModule.values[i]),
                      recommended:
                          _kind.defaultModules.contains(SpaceModule.values[i]),
                      canDisable: _enabledModules.length > 1 ||
                          !_enabledModules.contains(SpaceModule.values[i]),
                      onToggle: () {
                        AppHaptics.selection();
                        _toggleModule(SpaceModule.values[i]);
                      },
                    ),
                    if (i < SpaceModule.values.length - 1)
                      Divider(height: 1, color: palette.hairline),
                  ],
                ],
              ),
            ),
            if (showMembers) ...[
              const SizedBox(height: AppSpacing.lg),
              _SectionLabel(label: 'Members'),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  FilterChip(
                    avatar: PersonAvatar(
                      name: resolveSelfDisplayName(selfPerson),
                      colorKey: selfPerson?.avatarColorKey,
                      isSelf: true,
                      size: 22,
                    ),
                    label: Text(resolveSelfDisplayName(selfPerson)),
                    selected: true,
                    onSelected: null,
                  ),
                  for (final person in otherPeople)
                    FilterChip(
                      avatar: PersonAvatar(
                        name: person.name,
                        colorKey: person.avatarColorKey,
                        size: 22,
                      ),
                      label: Text(person.name),
                      selected: _selectedMemberIds.contains(person.id),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedMemberIds.add(person.id);
                          } else {
                            _selectedMemberIds.remove(person.id);
                          }
                        });
                      },
                    ),
                ],
              ),
            ],
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.lg),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: palette.outflowSubtle,
                  borderRadius: AppRadii.mdBorder,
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
                        _submitError!,
                        style: textTheme.bodySmall?.copyWith(
                          color: palette.outflow,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(
                _saving
                    ? 'Saving...'
                    : (_isEditing ? 'Save changes' : 'Create space'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;

  const _SectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: context.palette.inkSecondary,
            fontWeight: FontWeight.w600,
          ),
    );
  }
}

class _KindOptionTile extends StatelessWidget {
  final SpaceKind kind;
  final bool selected;
  final String colorKey;
  final bool enabled;
  final VoidCallback? onTap;

  const _KindOptionTile({
    required this.kind,
    required this.selected,
    required this.colorKey,
    this.enabled = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Opacity(
      opacity: enabled ? 1.0 : 0.6,
      child: TactilePressable(
        onTap: onTap,
        pressedScale: 0.99,
        borderRadius: AppRadii.mdBorder,
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: selected ? palette.accentSubtle : palette.surfaceRaised,
            borderRadius: AppRadii.mdBorder,
            border: Border.all(
              color: selected ? palette.accent : palette.hairline,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              SpaceBadge(
                iconKey: kind.defaultIconKey,
                colorKey: selected ? colorKey : 'slate',
                size: 36,
                iconSize: 18,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kind.label,
                      style: textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      kind.subtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 20,
                  color: palette.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IconOptionTile extends StatelessWidget {
  final String iconKey;
  final String colorKey;
  final bool selected;
  final VoidCallback onTap;

  const _IconOptionTile({
    required this.iconKey,
    required this.colorKey,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tint = palette.tintFor(colorKey);

    return TactilePressable(
      onTap: onTap,
      borderRadius: AppRadii.mdBorder,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: selected ? tint.subtleFill : palette.surfaceRaised,
          borderRadius: AppRadii.mdBorder,
          border: Border.all(
            color: selected ? tint.foreground : palette.hairline,
            width: selected ? 1.5 : 1,
          ),
        ),
        alignment: Alignment.center,
        child: Icon(
          AppIcons.forKey(iconKey),
          size: 20,
          color: selected ? tint.foreground : palette.inkSecondary,
        ),
      ),
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  final String colorKey;
  final bool selected;
  final VoidCallback onTap;

  const _ColorSwatch({
    required this.colorKey,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = palette.tintFor(colorKey).foreground;
    final iconColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
            ? Colors.white
            : Colors.black;

    return TactilePressable(
      onTap: onTap,
      borderRadius: AppRadii.pillBorder,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(color: palette.inkPrimary, width: 2)
                  : null,
            ),
            alignment: Alignment.center,
            child: selected
                ? Icon(Icons.check_rounded, size: 18, color: iconColor)
                : null,
          ),
        ),
      ),
    );
  }
}

class _ModuleToggleRow extends StatelessWidget {
  final SpaceModule module;
  final bool enabled;
  final bool recommended;
  final bool canDisable;
  final VoidCallback onToggle;

  const _ModuleToggleRow({
    required this.module,
    required this.enabled,
    required this.recommended,
    required this.canDisable,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      key: Key('module_toggle_${module.name}'),
      onTap: canDisable ? onToggle : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm + 2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          module.label,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      if (recommended) ...[
                        const SizedBox(width: AppSpacing.xs + 2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSubtle,
                            borderRadius: AppRadii.smBorder,
                          ),
                          child: Text(
                            'Recommended',
                            style: textTheme.labelSmall?.copyWith(
                              color: palette.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    module.description,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Checkbox(
              value: enabled,
              onChanged: canDisable ? (_) => onToggle() : null,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}
