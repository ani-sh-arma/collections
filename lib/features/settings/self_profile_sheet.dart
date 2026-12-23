import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';

/// Opens [SelfProfileSheet] as a modal bottom sheet to edit the user's own
/// profile and returns the saved [Person], or `null` if dismissed.
Future<Person?> showSelfProfileSheet(
  BuildContext context, {
  required Person self,
  required PersonRepository personRepo,
}) {
  return showModalBottomSheet<Person>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SelfProfileSheet(self: self, personRepo: personRepo),
  );
}

/// Bottom sheet form for editing the active user's profile details.
class SelfProfileSheet extends StatefulWidget {
  final Person self;
  final PersonRepository personRepo;

  const SelfProfileSheet({
    super.key,
    required this.self,
    required this.personRepo,
  });

  @override
  State<SelfProfileSheet> createState() => _SelfProfileSheetState();
}

class _SelfProfileSheetState extends State<SelfProfileSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _upiController;
  late final TextEditingController _phoneController;
  late String _colorKey;

  bool _saving = false;
  String? _nameError;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.self.name);
    _upiController = TextEditingController(text: widget.self.upiId ?? '');
    _phoneController = TextEditingController(text: widget.self.phone ?? '');

    final rawColor = widget.self.avatarColorKey.trim().toLowerCase();
    _colorKey = SpaceTint.canonicalKeys.contains(rawColor)
        ? rawColor
        : SpaceTint.canonicalKeys.first;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _upiController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;

    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _nameError = 'Enter your name';
        _submitError = null;
      });
      return;
    }

    final upi = _upiController.text.trim();
    final phone = _phoneController.text.trim();

    setState(() {
      _saving = true;
      _nameError = null;
      _submitError = null;
    });

    try {
      final updated = widget.self.copyWith(
        name: name,
        upiId: upi.isEmpty ? null : upi,
        phone: phone.isEmpty ? null : phone,
        avatarColorKey: _colorKey,
      );
      final saved = await widget.personRepo.updatePerson(updated);
      if (sl.isRegistered<PreferencesRepository>()) {
        await sl<PreferencesRepository>().setHasCompletedNameSetup(true);
      }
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
        _submitError = 'Could not save profile. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final previewName = _nameController.text.trim().isEmpty
        ? widget.self.name
        : _nameController.text.trim();

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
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
            Text('Your profile', style: textTheme.titleLarge),
            const SizedBox(height: AppSpacing.lg),
            Center(
              child: PersonAvatar(
                name: previewName,
                colorKey: _colorKey,
                isSelf: true,
                size: 64,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'Your display name',
                errorText: _nameError,
              ),
              onChanged: (_) {
                setState(() {
                  if (_nameError != null) {
                    _nameError = null;
                  }
                });
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _upiController,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'UPI ID',
                hintText: 'name@bank (optional)',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Phone number',
                hintText: 'Optional',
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
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving...' : 'Save profile'),
            ),
          ],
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
