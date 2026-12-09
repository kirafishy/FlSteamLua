import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:prism_ui/prism_ui.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/lua.dart';
import 'package:re_highlight/re_highlight.dart';

typedef MarkdownImageBuilder = Widget Function(
  BuildContext context,
  Uri uri,
  String? title,
  String? alt,
);

/// Selectable Markdown composed with Prism typography and controls.
///
/// Link and image policies belong to the caller that owns the document source.
class FlappMarkdown extends StatefulWidget {
  const FlappMarkdown({
    super.key,
    required this.data,
    this.textStyle,
    this.onTapLink,
    this.imageBuilder,
    this.syntaxTheme = const {},
    this.language = '',
    this.codeBackgroundColor,
    this.codeBorderColor,
  });

  final String data;
  final TextStyle? textStyle;
  final ValueChanged<String>? onTapLink;
  final MarkdownImageBuilder? imageBuilder;
  final Map<String, TextStyle> syntaxTheme;
  final String language;
  final Color? codeBackgroundColor;
  final Color? codeBorderColor;

  @override
  State<FlappMarkdown> createState() => _FlappMarkdownState();
}

class _FlappMarkdownState extends State<FlappMarkdown> {
  late List<md.Node> _nodes = _parse();
  final _links = <TapGestureRecognizer>[];
  final _highlight = Highlight()
    ..registerLanguage('lua', langLua)
    ..registerLanguage('javascript', langJavascript)
    ..registerLanguage('json', langJson)
    ..registerLanguage('ini', langIni);

  List<md.Node> _parse() => md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parse(widget.data);

  @override
  void didUpdateWidget(FlappMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) _nodes = _parse();
  }

  void _disposeLinks() {
    for (final link in _links) {
      link.dispose();
    }
    _links.clear();
  }

  @override
  void dispose() {
    _disposeLinks();
    super.dispose();
  }

  TextStyle get _body =>
      widget.textStyle ??
      AppTextStyle.subheadline
          .of(context)
          .copyWith(color: context.colorScheme.onSurface);

  @override
  Widget build(BuildContext context) {
    _disposeLinks();
    return SelectionArea(child: _blocks(_nodes));
  }

  Widget _blocks(List<md.Node> nodes) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var index = 0; index < nodes.length; index++) ...[
        if (index > 0) const SizedBox(height: 12),
        _block(nodes[index]),
      ],
    ],
  );

  Widget _block(md.Node node) {
    if (node is! md.Element) return _text([node], _body);
    final children = node.children ?? const <md.Node>[];
    return switch (node.tag) {
      'h1' => _text(
        children,
        AppTextStyle.title1.of(context, emphasized: true),
      ),
      'h2' => _text(
        children,
        AppTextStyle.title2.of(context, emphasized: true),
      ),
      'h3' => _text(children, AppTextStyle.headline.of(context)),
      'h4' ||
      'h5' ||
      'h6' => _text(children, _body.copyWith(fontWeight: FontWeight.w600)),
      'ul' || 'ol' => _list(node),
      'blockquote' => DecoratedBox(
        decoration: BoxDecoration(
          color: context.colorScheme.surfaceContainerHighest,
          border: Border(
            left: BorderSide(color: context.colorScheme.primary, width: 3),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: _blocks(children),
        ),
      ),
      'pre' => _code(node),
      'table' => _table(node),
      'hr' => const Divider(),
      'p' || 'li' => _text(children, _body),
      _ => _text([node], _body),
    };
  }

  Widget _text(
    List<md.Node> nodes,
    TextStyle style, {
    TextAlign textAlign = TextAlign.start,
  }) => Text.rich(
    TextSpan(style: style, children: _inlines(nodes, style)),
    textAlign: textAlign,
  );

  List<InlineSpan> _inlines(
    List<md.Node> nodes,
    TextStyle style, [
    TapGestureRecognizer? link,
  ]) => [
    for (final node in nodes)
      if (node is! md.Element)
        TextSpan(text: node.textContent, style: style, recognizer: link)
      else
        _inline(node, style, link),
  ];

  InlineSpan _inline(
    md.Element node,
    TextStyle style,
    TapGestureRecognizer? link,
  ) {
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'br':
        return const TextSpan(text: '\n');
      case 'img':
        final uri = Uri.tryParse(node.attributes['src'] ?? '');
        final alt = node.attributes['alt'] ?? node.textContent;
        if (uri == null || widget.imageBuilder == null) {
          return TextSpan(text: alt, style: style, recognizer: link);
        }
        return WidgetSpan(
          child: widget.imageBuilder!(
            context,
            uri,
            node.attributes['title'],
            alt,
          ),
        );
      case 'input':
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Checkbox(
            value: node.attributes.containsKey('checked'),
            onChanged: null,
          ),
        );
      case 'a':
        final onTap = widget.onTapLink;
        final href = node.attributes['href'];
        if (onTap != null && href != null) {
          link = TapGestureRecognizer()..onTap = () => onTap(href);
          _links.add(link);
        }
        style = style.copyWith(
          color: context.colorScheme.primary,
          decoration: TextDecoration.underline,
        );
      case 'strong' || 'b':
        style = style.copyWith(fontWeight: FontWeight.bold);
      case 'em' || 'i':
        style = style.copyWith(fontStyle: FontStyle.italic);
      case 'del' || 's':
        style = style.copyWith(decoration: TextDecoration.lineThrough);
      case 'code':
        style = style.copyWith(
          fontFamily: 'JetBrainsMono',
          backgroundColor:
              widget.codeBackgroundColor ??
              context.colorScheme.surfaceContainerHighest,
        );
    }
    return TextSpan(children: _inlines(children, style, link));
  }

  Widget _list(md.Element list) {
    final items = list.children!.whereType<md.Element>().toList();
    final start = int.parse(list.attributes['start'] ?? '1');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < items.length; index++)
          Padding(
            padding: EdgeInsets.only(bottom: index + 1 < items.length ? 4 : 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    list.tag == 'ol' ? '${start + index}.' : '•',
                    style: _body,
                  ),
                ),
                Expanded(child: _listItem(items[index])),
              ],
            ),
          ),
      ],
    );
  }

  Widget _listItem(md.Element item) {
    final blocks = <Widget>[];
    var inline = <md.Node>[];
    for (final child in item.children!) {
      if (child is md.Element &&
          const {'p', 'ul', 'ol', 'pre', 'blockquote'}.contains(child.tag)) {
        if (inline.isNotEmpty) blocks.add(_text(inline, _body));
        inline = [];
        blocks.add(_block(child));
      } else {
        inline.add(child);
      }
    }
    if (inline.isNotEmpty) blocks.add(_text(inline, _body));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < blocks.length; index++) ...[
          if (index > 0) const SizedBox(height: 4),
          blocks[index],
        ],
      ],
    );
  }

  Widget _code(md.Element block) {
    final code = block.children!.single as md.Element;
    final source = code.textContent.replaceFirst(RegExp(r'\n$'), '');
    final language =
        code.attributes['class']?.replaceFirst('language-', '') ??
        widget.language;
    final style = _body.copyWith(fontFamily: 'JetBrainsMono');
    TextSpan span = TextSpan(text: source, style: style);
    if (widget.syntaxTheme.isNotEmpty &&
        _highlight.getLanguage(language) != null) {
      final renderer = TextSpanRenderer(style, widget.syntaxTheme);
      _highlight.highlight(code: source, language: language).render(renderer);
      span = renderer.span!;
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color:
            widget.codeBackgroundColor ??
            context.colorScheme.surfaceContainerHighest,
        borderRadius: AppRadius.sm,
        border: widget.codeBorderColor == null
            ? null
            : Border.all(color: widget.codeBorderColor!),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text.rich(span),
      ),
    );
  }

  Widget _table(md.Element table) {
    final rows = table.children!
        .whereType<md.Element>()
        .expand((section) => section.children!.whereType<md.Element>())
        .toList();
    return Table(
      border: TableBorder.all(color: context.colorScheme.outlineVariant),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        for (final row in rows)
          TableRow(
            children: [
              for (final cell in row.children!.whereType<md.Element>())
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: _text(
                    cell.children!,
                    cell.tag == 'th'
                        ? _body.copyWith(fontWeight: FontWeight.w600)
                        : _body,
                    textAlign: switch (cell.attributes['align']) {
                      'center' => TextAlign.center,
                      'right' => TextAlign.right,
                      _ => TextAlign.start,
                    },
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
