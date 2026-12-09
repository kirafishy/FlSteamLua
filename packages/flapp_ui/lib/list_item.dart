// Setting interactions from FlClash deba70d80d2af509171f9c6465de9d14719f0399.
// Rows, popups, inputs and controls are composed from Prism UI.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

sealed class _SettingAction {
  const _SettingAction();
}

final class _OptionsAction<T> extends _SettingAction {
  const _OptionsAction({
    required this.options,
    required this.value,
    required this.textBuilder,
    required this.onChanged,
    required this.sectionStarts,
  });

  final List<T> options;
  final T value;
  final String Function(T) textBuilder;
  final ValueChanged<T>? onChanged;
  final Set<T> sectionStarts;
}

final class _ToggleAction extends _SettingAction {
  const _ToggleAction({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;
}

final class _CheckboxAction extends _SettingAction {
  const _CheckboxAction({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool?>? onChanged;
}

final class _InputAction extends _SettingAction {
  const _InputAction({
    required this.title,
    required this.value,
    required this.onChanged,
    this.suffixText,
    this.resetValue,
    this.validator,
    this.maxLength,
    this.keyboardType,
  });

  final String title;
  final String value;
  final ValueChanged<String?>? onChanged;
  final String? suffixText;
  final String? resetValue;
  final FormFieldValidator<String>? validator;
  final int? maxLength;
  final TextInputType? keyboardType;
}

class ListItem<T> extends StatelessWidget {
  ListItem.options({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding,
    required List<T> options,
    required T value,
    required String Function(T) textBuilder,
    required ValueChanged<T>? onChanged,
    Set<T> sectionStarts = const {},
    this.horizontalTitleGap,
    this.minTileHeight,
    this.minVerticalPadding,
    this.alignment = ListRowAlignment.center,
  }) : _action = _OptionsAction<T>(
         options: options,
         value: value,
         textBuilder: textBuilder,
         onChanged: onChanged,
         sectionStarts: sectionStarts,
       ),
       trailing = null;

  ListItem.toggle({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding,
    required bool value,
    ValueChanged<bool>? onChanged,
    this.horizontalTitleGap,
    this.minTileHeight,
    this.minVerticalPadding,
    this.alignment = ListRowAlignment.center,
  }) : _action = _ToggleAction(value: value, onChanged: onChanged),
       trailing = null;

  ListItem.checkbox({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding,
    bool value = false,
    ValueChanged<bool?>? onChanged,
    this.horizontalTitleGap,
    this.minTileHeight,
    this.minVerticalPadding,
    this.alignment = ListRowAlignment.center,
  }) : _action = _CheckboxAction(value: value, onChanged: onChanged),
       trailing = null;

  ListItem.input({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding,
    this.trailing,
    required String dialogTitle,
    required String value,
    required ValueChanged<String?>? onChanged,
    String? suffixText,
    String? resetValue,
    FormFieldValidator<String>? validator,
    int? maxLength,
    TextInputType? keyboardType,
    this.horizontalTitleGap,
    this.minTileHeight,
    this.minVerticalPadding,
    this.alignment = ListRowAlignment.center,
  }) : _action = _InputAction(
         title: dialogTitle,
         value: value,
         onChanged: onChanged,
         suffixText: suffixText,
         resetValue: resetValue,
         validator: validator,
         maxLength: maxLength,
         keyboardType: keyboardType,
       );

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final EdgeInsetsGeometry? padding;
  final double? horizontalTitleGap;
  final double? minTileHeight;
  final double? minVerticalPadding;
  final ListRowAlignment alignment;
  final _SettingAction _action;

  Widget _row(
    BuildContext context, {
    VoidCallback? onPressed,
    Widget? trailing,
    double trailingInset = 0,
  }) {
    final insets = context.listInsets;
    return DecorationListItem(
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: trailing ?? this.trailing,
      contentPadding:
          padding ??
          EdgeInsetsDirectional.only(
            start: insets.leading,
            end: insets.trailing - trailingInset,
          ),
      horizontalTitleGap: horizontalTitleGap,
      minHeight: minTileHeight,
      minVerticalPadding: minVerticalPadding,
      alignment: alignment,
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (_action) {
      final _OptionsAction<dynamic> action => _options(
        context,
        action as _OptionsAction<T>,
      ),
      final _ToggleAction action => _row(
        context,
        onPressed: action.onChanged == null
            ? null
            : () => action.onChanged!(!action.value),
        trailingInset: Switch.edgeInset,
        trailing: Switch(value: action.value, onChanged: action.onChanged),
      ),
      final _CheckboxAction action => _row(
        context,
        onPressed: action.onChanged == null
            ? null
            : () => action.onChanged!(!action.value),
        trailingInset: Checkbox.edgeInset,
        trailing: Checkbox(value: action.value, onChanged: action.onChanged),
      ),
      final _InputAction action => _row(
        context,
        onPressed: action.onChanged == null
            ? null
            : () async {
                final value = await showFloatingDialog<String>(
                  context: context,
                  child: InputDialog(
                    title: action.title,
                    value: action.value,
                    suffixText: action.suffixText,
                    resetValue: action.resetValue,
                    validator: action.validator,
                    maxLength: action.maxLength,
                    keyboardType: action.keyboardType,
                  ),
                );
                action.onChanged!(value);
              },
      ),
    };
  }

  Widget _options(BuildContext context, _OptionsAction<T> action) {
    final onChanged = action.onChanged;
    PopupOpen? openMenu;
    return _row(
      context,
      onPressed: onChanged == null ? null : () => openMenu?.call(),
      trailingInset: _OptionsValueButton.endInset,
      trailing: PopupAnchor(
        targetBuilder: (open) {
          openMenu = open;
          return _OptionsValueButton(
            label: action.textBuilder(action.value),
            onPressed: onChanged == null ? null : open,
          );
        },
        popupBuilder: (_) => PopupMenu(
          items: [
            for (final option in action.options)
              PopupMenuItem(
                label: action.textBuilder(option),
                checked: option == action.value,
                section: action.sectionStarts.contains(option)
                    ? const PopupMenuSection()
                    : null,
                onPressed: onChanged == null ? null : () => onChanged(option),
              ),
          ],
        ),
      ),
    );
  }
}

class _OptionsValueButton extends StatelessWidget {
  const _OptionsValueButton({required this.label, required this.onPressed});

  static const _padding = 8.0;
  static const endInset = _padding + 5.7;
  static const _maxWidth = 160.0;

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: ButtonStyle.from(
      foregroundColor: context.colorScheme.onSurfaceVariant,
      textStyle: context.listTitleStyle,
      padding: const EdgeInsets.symmetric(horizontal: _padding),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: PopupValueText(
              label,
              alignment: AlignmentDirectional.centerEnd,
            ),
          ),
        ),
        const GlyphIcon(Glyphs.picker),
      ],
    ),
  );
}
