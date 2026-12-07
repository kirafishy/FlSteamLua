// From FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Presentation imports adapted for FlSteamLua. SPDX-License-Identifier: GPL-3.0-only
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'context.dart';
import 'dialog.dart';
import 'form_row.dart';
import 'icons/icons.dart';
import 'localization.dart';
import 'loading.dart';
import 'metrics.dart';
import 'scroll.dart';
import 'sheet_header.dart';
import 'shape.dart';
import 'side_sheet.dart';
import 'surface.dart';
import 'switch.dart';
import 'typography.dart';

const double _headerHeight = 68;
const double _headerActionSize = 44;
const double _sectionsTopPadding = 44;

class FormPageAction {
  const FormPageAction({
    required this.glyph,
    required this.tooltip,
    required this.onPressed,
  });

  final Glyph glyph;
  final String tooltip;
  final VoidCallback? onPressed;
}

/// A form shown by [showFormSheet]: grouped rows under a floating bar with
/// cancel and save fixed at its foot.
class FormPage extends StatelessWidget {
  const FormPage({
    super.key,
    required this.title,
    required this.onSave,
    required this.children,
    this.saveLabel,
    this.actions = const [],
    this.error,
    this.saving = false,
    this.canSave = true,
    this.onCancel,
    this.onBack,
    this.showActions = true,
  });

  final String title;
  final VoidCallback onSave;
  final List<FormPageAction> actions;
  final String? error;
  final bool saving;
  final bool canSave;
  final VoidCallback? onCancel;
  final VoidCallback? onBack;
  final bool showActions;
  final String? saveLabel;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          fit: FlexFit.loose,
          child: _FormBody(
            title: title,
            actions: actions,
            error: error,
            onBack: onBack,
            children: children,
          ),
        ),
        if (showActions)
          _FormActions(
            onSave: onSave,
            saving: saving,
            canSave: canSave,
            saveLabel: saveLabel,
            onCancel: onCancel,
          ),
      ],
    );
  }
}

/// Grouped form rows with cancel and save actions in the side sheet toolbar.
class FormSideSheet extends StatelessWidget {
  const FormSideSheet({
    super.key,
    required this.title,
    required this.onSave,
    required this.children,
    this.saveLabel,
    this.saving = false,
    this.canSave = true,
    this.onCancel,
  });

  final String title;
  final VoidCallback onSave;
  final List<Widget> children;
  final String? saveLabel;
  final bool saving;
  final bool canSave;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => SideSheetScaffold(
    title: title,
    leading: SideSheetHeaderButton(
      key: const ValueKey('form-side-sheet-cancel'),
      tooltip: context.l10n.cancel,
      onPressed: saving && onCancel == null
          ? null
          : onCancel ?? () => Navigator.of(context).pop(),
      icon: const GlyphIcon(AppGlyphs.close, size: 24),
    ),
    actions: [
      SideSheetHeaderButton(
        key: const ValueKey('form-side-sheet-save'),
        tooltip: saveLabel ?? context.l10n.save,
        onPressed: saving || !canSave ? null : onSave,
        icon: saving
            ? const CommonCircleLoading(size: 20)
            : const GlyphIcon(AppGlyphs.check, size: 24),
      ),
    ],
    body: CommonScrollBar(
      controller: null,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          SideSheetScaffold.headerHeight + 16,
          16,
          20,
        ),
        children: children,
      ),
    ),
  );
}

class _FormBody extends StatelessWidget {
  const _FormBody({
    required this.title,
    required this.actions,
    required this.error,
    required this.onBack,
    required this.children,
  });

  final String title;
  final List<FormPageAction> actions;
  final String? error;
  final VoidCallback? onBack;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final pageColor = SurfaceLevel.page.colorOf(context.colorScheme);
    return Stack(
      children: [
        ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, _sectionsTopPadding, 16, 20),
          children: [
            _FormErrorBanner(message: error),
            ...children,
          ],
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: _headerHeight,
          child: FloatingHeader(
            backgroundColor: pageColor,
            child: _FormHeader(title: title, actions: actions, onBack: onBack),
          ),
        ),
      ],
    );
  }
}

class _FormHeader extends StatelessWidget {
  const _FormHeader({
    required this.title,
    required this.actions,
    required this.onBack,
  });

  final String title;
  final List<FormPageAction> actions;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: NavigationToolbar(
        leading: onBack == null
            ? null
            : Center(
                widthFactor: 1,
                child: _FormActionButton(
                  action: FormPageAction(
                    glyph: AppGlyphs.chevronBack,
                    tooltip: context.l10n.back,
                    onPressed: onBack,
                  ),
                ),
              ),
        middle: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: AppTextStyle.headline.of(context),
        ),
        trailing: actions.isEmpty
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  for (final action in actions)
                    _FormActionButton(action: action),
                ],
              ),
        middleSpacing: 8,
      ),
    );
  }
}

class _FormActionButton extends StatelessWidget {
  const _FormActionButton({required this.action});

  final FormPageAction action;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: action.tooltip,
      onPressed: action.onPressed,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(_headerActionSize),
        fixedSize: const Size.square(_headerActionSize),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: context.raisedSurfaceLevel.colorOf(
          context.colorScheme,
        ),
        foregroundColor: context.colorScheme.onSurfaceVariant,
        shape: AppShape.circle,
      ),
      icon: GlyphIcon(action.glyph, size: 20),
    );
  }
}

class _FormActions extends StatelessWidget {
  const _FormActions({
    required this.onSave,
    required this.saving,
    required this.canSave,
    required this.saveLabel,
    required this.onCancel,
  });

  final VoidCallback onSave;
  final bool saving;
  final bool canSave;
  final String? saveLabel;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: AlertActions(
        actions: [
          TextButton(
            onPressed: saving && onCancel == null
                ? null
                : onCancel ?? () => Navigator.of(context).pop(),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: saving || !canSave ? null : onSave,
            child: saving
                ? const CommonCircleLoading(size: 18)
                : Text(saveLabel ?? context.l10n.save),
          ),
        ],
      ),
    );
  }
}

class _FormErrorBanner extends StatelessWidget {
  const _FormErrorBanner({required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final message = this.message;
    return AnimatedSize(
      duration: context.motionDuration(midDuration),
      alignment: Alignment.topCenter,
      child: message == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: context.colorScheme.errorContainer,
                  shape: AppShape.md,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GlyphIcon(
                        AppGlyphs.error,
                        size: 20,
                        color: context.colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message,
                          style: AppTextStyle.body
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onErrorContainer,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class FormRowSwitch extends StatelessWidget {
  const FormRowSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return FormRow(
      title: title,
      onPressed: onChanged == null ? null : () => onChanged!(!value),
      trailing: CommonSwitch(value: value, onChanged: onChanged),
    );
  }
}
