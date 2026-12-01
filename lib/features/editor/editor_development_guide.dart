import 'package:flutter/material.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;

enum EditorGuideKind { lua, contentSource, subscriptionUrl }

Future<void> showEditorDevelopmentGuide(
  BuildContext context, {
  required EditorGuideKind kind,
}) async {
  await ui.showModalSideSheet<void>(
    context: context,
    builder: (_) => _EditorDevelopmentGuide(kind: kind),
  );
}

class _EditorDevelopmentGuide extends StatefulWidget {
  const _EditorDevelopmentGuide({required this.kind});

  final EditorGuideKind kind;

  @override
  State<_EditorDevelopmentGuide> createState() =>
      _EditorDevelopmentGuideState();
}

class _EditorDevelopmentGuideState extends State<_EditorDevelopmentGuide> {
  final _scrollController = ScrollController();
  late AssetBundle _bundle;
  late String _asset;
  Future<String>? _document;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).languageCode == 'zh'
        ? 'zh'
        : 'en';
    final subject = switch (widget.kind) {
      EditorGuideKind.lua => 'lua',
      EditorGuideKind.contentSource => 'content_source',
      EditorGuideKind.subscriptionUrl => 'subscription_url',
    };
    final asset = 'docs/editor_${subject}_$language.md';
    final bundle = DefaultAssetBundle.of(context);
    if (_document == null || asset != _asset || bundle != _bundle) {
      _asset = asset;
      _bundle = bundle;
      _document = bundle.loadString(asset);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ui.SideSheetScaffold(
    title: context.l10n.editorDevelopmentGuide,
    body: Padding(
      padding: const EdgeInsets.only(top: ui.SideSheetScaffold.headerHeight),
      child: FutureBuilder<String>(
        future: _document,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: ui.CommonCircleLoading.page());
          }
          if (snapshot.hasError) {
            return ui.NullStatus(
              illustration: ui.NullStatusIllustration.error,
              label: context.l10n.operationFailed,
              description: snapshot.error.toString(),
              action: ui.TonalButton(
                label: context.l10n.retry,
                onPressed: () => setState(() {
                  _document = _bundle.loadString(_asset);
                }),
              ),
            );
          }
          return ui.CommonScrollBar(
            controller: _scrollController,
            child: ui.FadeEdge(
              side: ui.FadeEdgeSide.both,
              child: SingleChildScrollView(
                key: const ValueKey('editor-development-guide-scroll'),
                controller: _scrollController,
                padding: EdgeInsets.fromLTRB(
                  24,
                  24,
                  24,
                  24 + MediaQuery.paddingOf(context).bottom,
                ),
                child: ui.ReleaseNotes(data: snapshot.requireData),
              ),
            ),
          );
        },
      ),
    ),
  );
}
