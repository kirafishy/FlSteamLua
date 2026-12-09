import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../dlc_management/lua_dlc_document.dart';
import '../dlc_management/lua_dlc_status.dart';
import '../steam_protocol/steam_dlc_catalog.dart';
import 'lua_import_summary.dart';

Future<void> showLuaStructureSheet(
  BuildContext context, {
  required LuaImportSummary summary,
  SteamDlcCatalog? catalog,
  Future<SteamDlcCatalog?>? catalogFuture,
  SteamDlcCatalogService? catalogService,
}) => ui.showModalSideSheet<void>(
  context: ui.sheetNavigatorOf(context).context,
  builder: (_) => LuaStructurePage(
    summary: summary,
    catalog: catalog,
    catalogFuture: catalogFuture,
    catalogService: catalogService,
  ),
);

class LuaStructurePage extends StatefulWidget {
  const LuaStructurePage({
    super.key,
    required this.summary,
    this.catalog,
    this.catalogFuture,
    this.catalogService,
  });

  final LuaImportSummary summary;
  final SteamDlcCatalog? catalog;
  final Future<SteamDlcCatalog?>? catalogFuture;
  final SteamDlcCatalogService? catalogService;

  @override
  State<LuaStructurePage> createState() => _LuaStructurePageState();
}

class _LuaStructurePageState extends State<LuaStructurePage> {
  final _scroll = ScrollController();
  late SteamDlcCatalog? _catalog = widget.catalog;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.catalogService != null || widget.catalogFuture != null) {
      unawaited(_loadMetadata());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadMetadata({bool refresh = false}) async {
    setState(() => _loading = true);
    try {
      final service = widget.catalogService;
      var catalog = refresh
          ? await service!.load(widget.summary.targetAppId, forceRefresh: true)
          : await widget.catalogFuture ?? _catalog;
      if (catalog == null && service != null) {
        catalog = await service.load(widget.summary.targetAppId);
      }
      if (!mounted) return;
      setState(() => _catalog = catalog);
      if (catalog != null && service != null) {
        catalog = await service.classify(
          catalog,
          widget.summary.apps.map((app) => app.appId),
        );
        catalog = await service.resolve(catalog, forceRefresh: refresh);
        if (mounted) setState(() => _catalog = catalog);
      }
    } catch (error) {
      if (mounted && refresh) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final catalog = _catalog;
    final summary = catalog == null
        ? widget.summary
        : widget.summary.classify(
            knownDlcIds: catalog.dlcIds,
            knownDepotIds: catalog.knownDepotIds,
          );
    final keyedIds = {
      for (final command in summary.commands)
        if (command.hasDepotKey) command.appId,
    };
    // Reuse management's DLC ownership rules for the recognized declarations,
    // including Lua files that contain only a DLC's linked depot records.
    final dlcDocument = LuaDlcDocument.parse(
      source: summary.commands
          .where((command) => command.kind == LuaImportCommandKind.addAppId)
          .map((command) => command.luaCall)
          .join('\n'),
      targetAppId: summary.targetAppId,
      knownDlcIds: catalog?.dlcIds ?? summary.dlcIds,
      dlcDepotIds: catalog?.dlcDepotIds ?? const {},
    );
    final configuredDlc = {
      for (final entry in dlcDocument.entries) entry.appId: entry,
    };
    final missingDlc = [
      for (final id in catalog?.dlcIds ?? <int>[])
        if (!configuredDlc.containsKey(id)) id,
    ];
    final emptySections = <String>[];

    Widget status(int appId) {
      final info = catalog?.dlcs[appId];
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 150),
        child: LuaDlcStatus(
          appId: appId,
          info: info,
          hasKey: configuredDlc[appId]?.hasKey ?? keyedIds.contains(appId),
          missingKeys: info?.depotKind == DlcDepotKind.separate
              ? info!.depotIds.difference(keyedIds)
              : const {},
        ),
      );
    }

    Widget appRow(int appId, String role, {bool missing = false}) {
      final info = catalog?.dlcs[appId];
      final name = appId == catalog?.appId
          ? catalog!.main.name
          : info?.localizedName(Localizations.localeOf(context).languageCode) ??
                '';
      return ui.DecorationListItem(
        key: ValueKey('lua-structure-$role-$appId'),
        leading: role == 'dlc' || missing
            ? flapp.AppImage(
                url: info?.imageUrl ?? '',
                width: 56,
                height: 34,
                borderRadius: BorderRadius.circular(6),
              )
            : null,
        title: Text(
          name.isEmpty ? l10n.contentImportAppIdLabel(appId) : name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: name.isEmpty
            ? null
            : Text(l10n.contentImportAppIdLabel(appId)),
        trailing: missing ? null : status(appId),
      );
    }

    final sections = <Widget>[];
    void section(String title, List<Widget> rows) {
      if (rows.isEmpty) {
        emptySections.add(title);
      } else {
        sections.add(ui.generateSection(title: title, items: rows));
      }
    }

    section(l10n.contentImportTargetApp, [
      for (final app in summary.apps)
        if (app.role == LuaImportAppRole.target) appRow(app.appId, 'target'),
    ]);
    section(l10n.contentImportDlcRecords, [
      for (final appId in configuredDlc.keys) appRow(appId, 'dlc'),
    ]);
    if (missingDlc.isNotEmpty) {
      section(l10n.luaStructureMissingDlc, [
        for (final id in missingDlc) appRow(id, 'missing-dlc', missing: true),
      ]);
    }
    section(l10n.contentImportDepotRecords, [
      for (final app in summary.apps)
        if (app.role == LuaImportAppRole.depot)
          ui.DecorationListItem(
            key: ValueKey('lua-structure-depot-${app.appId}'),
            title: Text('${app.appId}'),
            trailing: status(app.appId),
          ),
    ]);
    section(l10n.contentImportOtherAppRecords, [
      for (final app in summary.apps)
        if (app.role == LuaImportAppRole.other) appRow(app.appId, 'other'),
    ]);
    section(l10n.contentImportTokenRecords, [
      for (final token in summary.tokenRecords)
        ui.DecorationListItem(
          title: Text(l10n.contentImportAppIdLabel(token.appId)),
        ),
    ]);
    section(l10n.contentImportManifestPins, [
      for (final pin in summary.manifestPins)
        flapp.FormRow(
          title: l10n.contentImportManifestIdentity(pin.appId, pin.value!),
          trailing: pin.buildId == null
              ? null
              : Text(l10n.contentImportManifestBuildId(pin.buildId!)),
        ),
    ]);
    if (emptySections.isNotEmpty) {
      sections.add(
        ui.generateSection(
          title: l10n.luaStructureNoRecords,
          items: [
            for (final title in emptySections)
              ui.DecorationListItem(
                title: Text(title),
                trailing: const ui.MetaChip(label: '0'),
              ),
          ],
        ),
      );
    }
    return flapp.SideSheetScaffold(
      title: l10n.contentImportLuaStructure,
      actions: [
        if (widget.catalogService != null)
          flapp.DashboardIconButton(
            key: const ValueKey('lua-structure-refresh'),
            glyph: flapp.AppGlyphs.refresh,
            tooltip: l10n.refresh,
            onPressed: _loading ? null : () => _loadMetadata(refresh: true),
          ),
      ],
      body: ui.Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          key: const ValueKey('lua-structure-scroll'),
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(
            16,
            flapp.pageContentTopInset + 8,
            16,
            24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_loading) const ui.ActivityIndicator(),
              ...sections,
              if (catalog == null && !_loading)
                ui.ListFooter(text: l10n.contentImportSteamCmdDlcUnavailable),
            ],
          ),
        ),
      ),
    );
  }
}
