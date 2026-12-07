// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'cloud_service.dart';

class CloudSaveDiagnosticsSheet extends StatefulWidget {
  const CloudSaveDiagnosticsSheet({
    super.key,
    required this.service,
    required this.save,
  });
  final CloudService service;
  final CloudSave save;
  @override
  State<CloudSaveDiagnosticsSheet> createState() =>
      _CloudSaveDiagnosticsSheetState();
}

class _CloudSaveDiagnosticsSheetState extends State<CloudSaveDiagnosticsSheet> {
  late Future<Map<String, String>> _metadata = widget.service
      .inspectSaveMetadata(widget.save);
  String _label(BuildContext context, String name) => switch (name) {
    'cn.cloudredirect' => context.l10n.cloudChangeNumber,
    'root_token.cloudredirect' => context.l10n.cloudRootTokens,
    'file_tokens.cloudredirect' => context.l10n.cloudFileTokens,
    _ => name,
  };

  @override
  Widget build(BuildContext context) => ui.SideSheetScaffold(
    title: context.l10n.diagnostics,
    actions: [
      ui.SideSheetHeaderButton(
        tooltip: context.l10n.refresh,
        icon: const ui.GlyphIcon(ui.AppGlyphs.refresh),
        onPressed: () => setState(
          () => _metadata = widget.service.inspectSaveMetadata(widget.save),
        ),
      ),
    ],
    body: FutureBuilder<Map<String, String>>(
      future: _metadata,
      builder: (context, snapshot) => Padding(
        padding: const EdgeInsets.only(
          top: ui.SideSheetScaffold.headerHeight + 16,
          bottom: 24,
        ),
        child: ui.NullStatusSwitcher(
          isLoading: snapshot.connectionState == ConnectionState.waiting,
          isEmpty: snapshot.hasError || (snapshot.data?.isEmpty ?? true),
          nullStatus: ui.NullStatus(
            label: snapshot.hasError
                ? context.l10n.failed
                : context.l10n.noDiagnosticsFound,
            description: snapshot.hasError ? '${snapshot.error}' : null,
          ),
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              ui.generateSection(
                items: [
                  for (final entry
                      in snapshot.data?.entries ??
                          const <MapEntry<String, String>>[])
                    ui.DecorationListItem(
                      title: Text(_label(context, entry.key)),
                      subtitle: SelectableText(entry.value.trim()),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
