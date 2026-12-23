import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/utils/share_file_utils.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'member_statement.dart';
import 'member_statement_charts.dart';

/// Renders [MemberStatementExportCard] off-screen via an [OverlayEntry] and
/// encodes it as a crisp PNG byte array safe for GPU texture height limits.
Future<Uint8List> captureMemberStatementPng(
  BuildContext context, {
  required MemberStatement statement,
  required Map<String, Person> peopleById,
  bool trimZeroDecimals = true,
  double logicalWidth = 420,
  double maxPixelRatio = 2.5,
  double maxTextureHeightPx = 10000,
}) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final mediaQuery = MediaQuery.of(context);
  final boundaryKey = GlobalKey();

  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -10000,
      top: 0,
      child: IgnorePointer(
        child: MediaQuery(
          data: mediaQuery.copyWith(textScaler: TextScaler.noScaling),
          child: RepaintBoundary(
            key: boundaryKey,
            child: MemberStatementExportCard(
              statement: statement,
              peopleById: peopleById,
              trimZeroDecimals: trimZeroDecimals,
              width: logicalWidth,
            ),
          ),
        ),
      ),
    ),
  );

  overlay.insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;

    final renderObject = boundaryKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) {
      throw StateError(
        'Could not locate RepaintBoundary for member statement capture.',
      );
    }

    if (renderObject.debugNeedsPaint) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      await WidgetsBinding.instance.endOfFrame;
    }

    final logicalHeight = renderObject.size.height;
    var safeRatio = maxPixelRatio;
    if (logicalHeight > 0 && logicalHeight * safeRatio > maxTextureHeightPx) {
      safeRatio = math.max(0.5, maxTextureHeightPx / logicalHeight);
    }

    final image = await renderObject.toImage(pixelRatio: safeRatio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode member statement image as PNG.');
      }
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    entry.remove();
    entry.dispose();
  }
}

/// Builds a filesystem-safe PNG filename for a member's statement report.
String buildMemberStatementFileName(MemberStatement statement) {
  final tripSlug = sanitizeFileSlug(statement.space.title, fallback: 'trip');
  final memberSlug = sanitizeFileSlug(
    statement.member.name,
    fallback: 'member',
  );
  return '${tripSlug}_${memberSlug}_statement.png';
}

Rect? _resolveShareOrigin(BuildContext context) {
  final renderObject = context.findRenderObject();
  if (renderObject is RenderBox && renderObject.hasSize) {
    final origin = renderObject.localToGlobal(Offset.zero);
    return origin & renderObject.size;
  }
  return null;
}

/// Opens a modal bottom sheet offering PNG visual report sharing, plain-text
/// sharing, and clipboard copy for [statement].
Future<void> showShareMemberStatementSheet(
  BuildContext context, {
  required MemberStatement statement,
  required Map<String, Person> peopleById,
  bool trimZeroDecimals = true,
  Future<Uint8List> Function()? renderPngOverride,
  Future<void> Function(
    Uint8List bytes,
    String fileName,
    String caption,
    String subject,
  )? shareImageOverride,
  Future<void> Function(String text, String subject)? shareTextOverride,
  Future<void> Function(String text)? copyTextOverride,
}) {
  final parentMessenger = ScaffoldMessenger.maybeOf(context);
  final fallbackOrigin = _resolveShareOrigin(context);

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ShareMemberStatementSheet(
      statement: statement,
      peopleById: peopleById,
      trimZeroDecimals: trimZeroDecimals,
      parentMessenger: parentMessenger,
      fallbackOrigin: fallbackOrigin,
      renderPngOverride: renderPngOverride,
      shareImageOverride: shareImageOverride,
      shareTextOverride: shareTextOverride,
      copyTextOverride: copyTextOverride,
    ),
  );
}

enum _ShareSheetAction { png, text, copy }

class _ShareMemberStatementSheet extends StatefulWidget {
  final MemberStatement statement;
  final Map<String, Person> peopleById;
  final bool trimZeroDecimals;
  final ScaffoldMessengerState? parentMessenger;
  final Rect? fallbackOrigin;
  final Future<Uint8List> Function()? renderPngOverride;
  final Future<void> Function(
    Uint8List bytes,
    String fileName,
    String caption,
    String subject,
  )? shareImageOverride;
  final Future<void> Function(String text, String subject)? shareTextOverride;
  final Future<void> Function(String text)? copyTextOverride;

  const _ShareMemberStatementSheet({
    required this.statement,
    required this.peopleById,
    required this.trimZeroDecimals,
    this.parentMessenger,
    this.fallbackOrigin,
    this.renderPngOverride,
    this.shareImageOverride,
    this.shareTextOverride,
    this.copyTextOverride,
  });

  @override
  State<_ShareMemberStatementSheet> createState() =>
      _ShareMemberStatementSheetState();
}

class _ShareMemberStatementSheetState
    extends State<_ShareMemberStatementSheet> {
  _ShareSheetAction? _activeAction;
  String? _errorMessage;

  bool get _isBusy => _activeAction != null;

  String get _subject {
    final title = isDefaultSelfName(widget.statement.member.name)
        ? 'Expense statement'
        : "${widget.statement.member.name}'s statement";
    return '${widget.statement.space.title} — $title';
  }

  Future<void> _handleSharePng(BuildContext rowContext) async {
    if (_isBusy) return;
    final origin = _resolveShareOrigin(rowContext) ?? widget.fallbackOrigin;
    setState(() {
      _activeAction = _ShareSheetAction.png;
      _errorMessage = null;
    });

    try {
      final pngBytes = widget.renderPngOverride != null
          ? await widget.renderPngOverride!()
          : await captureMemberStatementPng(
              context,
              statement: widget.statement,
              peopleById: widget.peopleById,
              trimZeroDecimals: widget.trimZeroDecimals,
            );
      final fileName = buildMemberStatementFileName(widget.statement);
      final caption = formatMemberStatementCaption(
        widget.statement,
        trimZeroDecimals: widget.trimZeroDecimals,
      );
      if (widget.shareImageOverride != null) {
        await widget.shareImageOverride!(pngBytes, fileName, caption, _subject);
      } else {
        await shareBinaryFile(
          bytes: pngBytes,
          fileName: fileName,
          mimeType: 'image/png',
          text: caption,
          subject: _subject,
          sharePositionOrigin: origin,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _activeAction = null;
        _errorMessage =
            'Could not generate the image report. Try sharing text instead.';
      });
    }
  }

  Future<void> _handleShareText(BuildContext rowContext) async {
    if (_isBusy) return;
    final origin = _resolveShareOrigin(rowContext) ?? widget.fallbackOrigin;
    setState(() {
      _activeAction = _ShareSheetAction.text;
      _errorMessage = null;
    });

    try {
      final text = formatMemberStatementText(
        widget.statement,
        peopleById: widget.peopleById,
        trimZeroDecimals: widget.trimZeroDecimals,
      );
      if (widget.shareTextOverride != null) {
        await widget.shareTextOverride!(text, _subject);
      } else {
        await sharePlainText(
          text: text,
          subject: _subject,
          sharePositionOrigin: origin,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _activeAction = null;
        _errorMessage = 'Could not open the share sheet. Try copying instead.';
      });
    }
  }

  Future<void> _handleCopyText() async {
    if (_isBusy) return;
    setState(() {
      _activeAction = _ShareSheetAction.copy;
      _errorMessage = null;
    });

    try {
      final text = formatMemberStatementText(
        widget.statement,
        peopleById: widget.peopleById,
        trimZeroDecimals: widget.trimZeroDecimals,
      );
      if (widget.copyTextOverride != null) {
        await widget.copyTextOverride!(text);
      } else {
        await Clipboard.setData(ClipboardData(text: text));
      }
      unawaited(AppHaptics.selection());
      if (!mounted) return;
      Navigator.of(context).pop();
      final messenger = widget.parentMessenger;
      if (messenger != null && messenger.mounted) {
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Statement copied'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _activeAction = null;
        _errorMessage = 'Could not copy the statement. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final statement = widget.statement;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: palette.inkMuted.withValues(alpha: 0.4),
                borderRadius: AppRadii.pillBorder,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            isDefaultSelfName(statement.member.name)
                ? 'Share your statement'
                : "Share ${statement.member.name}'s statement",
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${statement.space.title} · Reconciled statement',
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.inkSecondary,
            ),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm + 2,
              ),
              decoration: BoxDecoration(
                color: palette.outflowSubtle,
                borderRadius: AppRadii.smBorder,
                border: Border.all(
                  color: palette.outflow.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: palette.outflow,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.outflow,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          Builder(
            builder: (rowContext) => _ShareOptionTile(
              key: const Key('share_statement_png_option'),
              icon: Icons.image_outlined,
              title: 'Share visual report (PNG)',
              subtitle:
                  'Charts, balance math & complete expense list as a crisp image',
              badgeLabel: 'Recommended',
              highlighted: true,
              isLoading: _activeAction == _ShareSheetAction.png,
              enabled: !_isBusy,
              onTap: () => unawaited(_handleSharePng(rowContext)),
            ),
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Builder(
            builder: (rowContext) => _ShareOptionTile(
              key: const Key('share_statement_text_option'),
              icon: Icons.notes_rounded,
              title: 'Share text breakdown',
              subtitle:
                  'WhatsApp-ready plain text with final payment & every expense',
              isLoading: _activeAction == _ShareSheetAction.text,
              enabled: !_isBusy,
              onTap: () => unawaited(_handleShareText(rowContext)),
            ),
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          _ShareOptionTile(
            key: const Key('share_statement_copy_option'),
            icon: Icons.copy_rounded,
            title: 'Copy full breakdown',
            subtitle: 'Copy complete text summary to clipboard',
            isLoading: _activeAction == _ShareSheetAction.copy,
            enabled: !_isBusy,
            onTap: () => unawaited(_handleCopyText()),
          ),
        ],
      ),
    );
  }
}

class _ShareOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? badgeLabel;
  final bool highlighted;
  final bool isLoading;
  final bool enabled;
  final VoidCallback onTap;

  const _ShareOptionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.badgeLabel,
    this.highlighted = false,
    required this.isLoading,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final borderColor = highlighted
        ? palette.accent.withValues(alpha: 0.45)
        : palette.hairline;
    final bgColor = highlighted ? palette.accentSubtle : palette.surfaceRaised;
    final iconBgColor = highlighted ? palette.accent : palette.surface;
    final iconColor = highlighted ? palette.onAccent : palette.inkPrimary;

    return AnimatedOpacity(
      opacity: enabled || isLoading ? 1.0 : 0.52,
      duration: AppMotion.effective(context, AppMotion.fast),
      child: Material(
        color: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdBorder,
          side: BorderSide(color: borderColor, width: highlighted ? 1.2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md + 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: iconBgColor,
                    borderRadius: AppRadii.smBorder,
                    border: highlighted
                        ? null
                        : Border.all(color: palette.hairline),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 20, color: iconColor),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: AppSpacing.xs + 2,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: palette.inkPrimary,
                            ),
                          ),
                          if (badgeLabel != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: palette.accent,
                                borderRadius: AppRadii.pillBorder,
                              ),
                              child: Text(
                                badgeLabel!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: palette.onAccent,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                if (isLoading)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.accent,
                    ),
                  )
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: highlighted ? palette.accent : palette.inkMuted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
