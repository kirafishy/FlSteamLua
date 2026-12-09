// From FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Grouped form composition for Prism UI. SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'icons.dart';

class FormRow extends StatelessWidget {
  const FormRow({
    super.key,
    required this.title,
    this.titleStyle,
    this.leading,
    this.trailing,
    this.invalid = false,
    this.onPressed,
    this.help,
  });

  static const _spacing = 16.0;
  static const _titleMaxLines = 2;
  static const _titleMaxWidthFactor = 0.5;

  final String title;
  final TextStyle? titleStyle;
  final Widget? leading;
  final Widget? trailing;
  final bool invalid;
  final VoidCallback? onPressed;
  final String? help;

  Widget _buildTitle(double maxWidth) {
    final label = TooltipLabel(
      title,
      maxLines: _titleMaxLines,
      style: titleStyle,
    );
    final help = this.help;
    final text = help == null
        ? label
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: label),
              Tooltip(
                message: help,
                triggerMode: TooltipTriggerMode.tap,
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: GlyphIcon(AppGlyphs.info, size: 18),
                ),
              ),
            ],
          );
    if (trailing == null) return Flexible(child: text);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: (maxWidth - _spacing) * _titleMaxWidthFactor,
      ),
      child: text,
    );
  }

  @override
  Widget build(BuildContext context) => DecorationListItem(
    invalid: invalid,
    onPressed: onPressed,
    minVerticalPadding: trailing == null ? null : 0,
    leading: leading,
    title: LayoutBuilder(
      builder: (context, constraints) => Row(
        spacing: _spacing,
        children: [
          _buildTitle(constraints.maxWidth),
          if (trailing != null)
            Flexible(
              child: IconTheme(
                data: IconThemeData(
                  size: 16.ap(context),
                  color: context.colorScheme.onSurfaceVariant.opacity60,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: DefaultTextStyle.merge(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    child: trailing!,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// An inline field aligned with the value at the end of a grouped form row.
class FormRowTextField extends StatelessWidget {
  const FormRowTextField({
    super.key,
    this.controller,
    this.initialValue,
    this.focusNode,
    this.hintText,
    this.keyboardType,
    this.textInputAction,
    this.inputFormatters,
    this.obscureText = false,
    this.autofocus = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.enabled = true,
    this.maxLines = 1,
    this.onChanged,
    this.onFieldSubmitted,
  }) : assert(controller == null || initialValue == null);

  static const _cursorWidth = 2.0;
  static const _caretMargin = 1 + _cursorWidth;

  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final String? hintText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final List<TextInputFormatter>? inputFormatters;
  final bool obscureText;
  final bool autofocus;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool enabled;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;

  @override
  Widget build(BuildContext context) {
    final towardEnd = switch (Directionality.of(context)) {
      TextDirection.ltr => 1.0,
      TextDirection.rtl => -1.0,
    };
    final hintText = this.hintText;
    return Transform.translate(
      offset: Offset(_caretMargin * towardEnd, 0),
      child: TextFormField(
        controller: controller,
        initialValue: initialValue,
        focusNode: focusNode,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        inputFormatters: inputFormatters,
        obscureText: obscureText,
        autofocus: autofocus,
        autocorrect: autocorrect,
        enableSuggestions: enableSuggestions,
        enabled: enabled,
        maxLines: maxLines,
        minLines: 1,
        onChanged: onChanged,
        onFieldSubmitted: onFieldSubmitted,
        textAlign: TextAlign.end,
        cursorWidth: _cursorWidth,
        style: AppTextStyle.body
            .of(context)
            .copyWith(
              color: enabled
                  ? context.colorScheme.onSurfaceVariant
                  : context.colorScheme.onSurface.opacity38,
            ),
        decoration: InputDecoration.collapsed(
          hintText: null,
          hint: hintText == null
              ? null
              : Padding(
                  padding: const EdgeInsetsDirectional.only(end: _caretMargin),
                  child: Text(
                    hintText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: AppTextStyle.body
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                ),
        ),
      ),
    );
  }
}

class FormRowSecretTextField extends StatefulWidget {
  const FormRowSecretTextField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText,
    this.keyboardType,
    this.textInputAction,
    this.inputFormatters,
    this.enabled = true,
    this.onChanged,
    this.onFieldSubmitted,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hintText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final List<TextInputFormatter>? inputFormatters;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;

  @override
  State<FormRowSecretTextField> createState() => _FormRowSecretTextFieldState();
}

class _FormRowSecretTextFieldState extends State<FormRowSecretTextField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    final localizations = UiLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: FormRowTextField(
            controller: widget.controller,
            focusNode: widget.focusNode,
            hintText: widget.hintText,
            keyboardType: widget.keyboardType ?? TextInputType.visiblePassword,
            obscureText: _obscure,
            textInputAction: widget.textInputAction,
            autocorrect: false,
            enableSuggestions: false,
            enabled: widget.enabled,
            inputFormatters: widget.inputFormatters,
            onChanged: widget.onChanged,
            onFieldSubmitted: widget.onFieldSubmitted,
          ),
        ),
        IconButton(
          tooltip: _obscure
              ? localizations.showPassword
              : localizations.hidePassword,
          onPressed: widget.enabled
              ? () => setState(() => _obscure = !_obscure)
              : null,
          style: const ButtonStyle(
            minimumSize: Size.square(40),
            fixedSize: Size.square(40),
            padding: EdgeInsets.zero,
          ),
          icon: GlyphIcon(_obscure ? AppGlyphs.eye : AppGlyphs.eyeOff),
        ),
      ],
    );
  }
}

class FormRowSelect<T> extends StatelessWidget {
  const FormRowSelect({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.enabled = true,
    this.menuItems = const [],
    this.help,
  });

  final String title;
  final T? value;
  final List<(T?, String)> options;
  final ValueChanged<T?>? onChanged;
  final bool enabled;
  final List<PopupMenuItem> menuItems;
  final String? help;

  @override
  Widget build(BuildContext context) {
    final current = options
        .where((option) => option.$1 == value)
        .map((option) => option.$2)
        .firstOrNull;
    final active = enabled && onChanged != null;
    PopupOpen? openMenu;
    return FormRow(
      title: title,
      help: help,
      onPressed: active ? () => openMenu?.call() : null,
      trailing: PopupAnchor(
        popupBuilder: (_) => PopupMenu(
          items: [
            ...menuItems,
            for (final option in options)
              PopupMenuItem(
                label: option.$2,
                checked: option.$1 == value,
                onPressed: () => onChanged?.call(option.$1),
              ),
          ],
        ),
        targetBuilder: (open) {
          openMenu = open;
          return TextButton(
            onPressed: active ? open : null,
            style: ButtonStyle.from(
              foregroundColor: context.colorScheme.onSurfaceVariant,
              textStyle: context.listTitleStyle,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: PopupValueText(
                      current ?? '',
                      alignment: AlignmentDirectional.centerEnd,
                    ),
                  ),
                ),
                const GlyphIcon(AppGlyphs.picker),
              ],
            ),
          );
        },
      ),
    );
  }
}
