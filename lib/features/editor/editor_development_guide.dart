import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/release_notes.dart' as appui;
import 'package:flutter/widgets.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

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
  Widget build(BuildContext context) => flapp.SideSheetScaffold(
    title: context.l10n.editorDevelopmentGuide,
    body: FutureBuilder<String>(
      future: _document,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: ui.ActivityIndicator.page());
        }
        if (snapshot.hasError) {
          return ui.NullStatus(
            illustration: flapp.AppIllustration.error,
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
        return ui.Scrollbar(
          controller: _scrollController,
          child: SingleChildScrollView(
            key: const ValueKey('editor-development-guide-scroll'),
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              24,
              flapp.SideSheetScaffold.headerHeight + 24,
              24,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            child: appui.ReleaseNotes(data: snapshot.requireData),
          ),
        );
      },
    ),
  );
}
