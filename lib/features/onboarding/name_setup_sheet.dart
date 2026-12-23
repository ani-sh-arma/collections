import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';

/// Opens [NameSetupSheet] as a non-dismissible modal bottom sheet on first
/// launch so the user can enter their real name or explicitly skip.
Future<Person?> showNameSetupSheet(
  BuildContext context, {
  required Person self,
  required PersonRepository personRepo,
  required PreferencesRepository preferencesRepo,
}) {
  return showModalBottomSheet<Person>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => NameSetupSheet(
      self: self,
      personRepo: personRepo,
      preferencesRepo: preferencesRepo,
    ),
  );
}

/// First-launch onboarding sheet capturing the user's display name, optional
/// UPI ID, and avatar color.
class NameSetupSheet extends StatefulWidget {
  final Person self;
  final PersonRepository personRepo;
  final PreferencesRepository preferencesRepo;

  const NameSetupSheet({
    super.key,
    required this.self,
    required this.personRepo,
    required this.preferencesRepo,
  });

  @override
  State<NameSetupSheet> createState() => _NameSetupSheetState();
}

class _NameSetupSheetState extends State<NameSetupSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _upiController;
  late final FocusNode _nameFocusNode;
  late final FocusNode _upiFocusNode;
  late String _colorKey;

  bool _saving = false;
  bool _skipping = false;
  String? _nameError;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: isDefaultSelfName(widget.self.name) ? '' : widget.self.name.trim(),
    );
    _upiController = TextEditingController(text: widget.self.upiId ?? '');
    _nameFocusNode = FocusNode();
    _upiFocusNode = FocusNode();

    final rawColor = widget.self.avatarColorKey.trim().toLowerCase();
    _colorKey = SpaceTint.canonicalKeys.contains(rawColor)
        ? rawColor
        : SpaceTint.canonicalKeys.first;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _nameFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _upiController.dispose();
    _nameFocusNode.dispose();
    _upiFocusNode.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _skipping) return;

    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _nameError = 'Enter your name';
        _submitError = null;
      });
      _nameFocusNode.requestFocus();
      return;
    }

    final upi = _upiController.text.trim();

    setState(() {
      _saving = true;
      _nameError = null;
      _submitError = null;
    });

    try {
      final updated = widget.self.copyWith(
        name: name,
        upiId: upi.isEmpty ? null : upi,
        avatarColorKey: _colorKey,
      );
      final saved = await widget.personRepo.updatePerson(updated);
      await widget.preferencesRepo.setHasCompletedNameSetup(true);
      AppHaptics.medium();
      if (!mounted) return;
      Navigator.of(context).pop(saved);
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
        _submitError = 'Could not save your name. Please try again.';
      });
    }
  }

  Future<void> _skip() async {
    if (_saving || _skipping) return;

    setState(() {
      _skipping = true;
      _submitError = null;
    });

    try {
      await widget.preferencesRepo.setHasCompletedNameSetup(true);
      AppHaptics.selection();
      if (!mounted) return;
      Navigator.of(context).pop(null);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _skipping = false;
        _submitError = 'Could not continue. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final busy = _saving || _skipping;
    final trimmedName = _nameController.text.trim();
    final previewName = trimmedName.isEmpty ? widget.self.name : trimmedName;

    return PopScope(
      canPop: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.xxl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: PersonAvatar(
                  name: previewName,
                  colorKey: _colorKey,
                  isSelf: true,
                  size: 68,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Welcome to Collections',
                style: textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Enter your name so trips, expense splits, and shared '
                'breakdowns show your real name instead of "You".',
                style: textTheme.bodyMedium?.copyWith(
                  color: palette.inkSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xl),
              TextField(
                key: const Key('name_setup_name_field'),
                controller: _nameController,
                focusNode: _nameFocusNode,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'Your name',
                  hintText: 'e.g. Anish',
                  errorText: _nameError,
                ),
                onChanged: (_) {
                  setState(() {
                    if (_nameError != null) {
                      _nameError = null;
                    }
                  });
                },
                onSubmitted: (_) => _upiFocusNode.requestFocus(),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const Key('name_setup_upi_field'),
                controller: _upiController,
                focusNode: _upiFocusNode,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'UPI ID (optional)',
                  hintText: 'name@bank',
                ),
                onSubmitted: (_) => _save(),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Avatar color',
                style: textTheme.titleSmall?.copyWith(
                  color: palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final key in SpaceTint.canonicalKeys)
                    _AvatarColorSwatch(
                      colorKey: key,
                      selected: _colorKey == key,
                      onTap: () {
                        AppHaptics.selection();
                        setState(() => _colorKey = key);
                      },
                    ),
                ],
              ),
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
                key: const Key('name_setup_continue_button'),
                onPressed: busy ? null : _save,
                child: Text(_saving ? 'Saving...' : 'Continue'),
              ),
              const SizedBox(height: AppSpacing.xs),
              TextButton(
                key: const Key('name_setup_skip_button'),
                onPressed: busy ? null : _skip,
                child: const Text('Skip for now'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AvatarColorSwatch extends StatelessWidget {
  final String colorKey;
  final bool selected;
  final VoidCallback onTap;

  const _AvatarColorSwatch({
    required this.colorKey,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = palette.tintFor(colorKey).foreground;
    final checkColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
            ? Colors.white
            : Colors.black;

    return Semantics(
      button: true,
      selected: selected,
      label: 'Color $colorKey',
      child: TactilePressable(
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
                  ? Icon(Icons.check_rounded, size: 18, color: checkColor)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
