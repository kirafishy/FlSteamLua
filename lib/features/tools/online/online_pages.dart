import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../ui/context.dart';
import '../../../ui/localization.dart';
import '../../../ui/ui.dart' as ui;
import '../../patching/patching_service.dart';
import 'online_services.dart';
import 'online_widgets.dart';

export 'trainer_page.dart';

typedef OnlineFixDownload =
    Future<void> Function(
      OnlineFixDetail detail,
      OnlineFixFile file,
      String referer,
    );

/// Source content for the game-patch browser; the parent owns page chrome.
class OnlineFixView extends StatefulWidget {
  const OnlineFixView({
    super.key,
    required this.service,
    required this.onDownload,
    this.onInstall,
    this.query = '',
    this.feed = OnlineFixFeed.recent,
    this.refreshToken = 0,
  });
  final OnlineFixService service;
  final OnlineFixDownload onDownload;
  final OnlineFixDownload? onInstall;
  final String query;
  final OnlineFixFeed feed;
  final int refreshToken;
  @override
  State<OnlineFixView> createState() => _OnlineFixViewState();
}

class _OnlineFixViewState extends State<OnlineFixView> {
  final _scroll = ScrollController();
  List<OnlineFixEntry> _entries = [];
  bool _busy = false;
  int _feedPage = 0;
  int _feedPages = 1;
  int _generation = 0;
  Object? _error;
  bool _errorWasAppend = false;

  bool get _searched => widget.query.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_handleScroll);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(OnlineFixView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query ||
        oldWidget.feed != widget.feed ||
        oldWidget.refreshToken != widget.refreshToken) {
      _entries = [];
      _feedPage = 0;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false, int? page}) async {
    final generation = append ? _generation : ++_generation;
    final query = widget.query.trim();
    final feed = widget.feed;
    setState(() {
      _busy = true;
      _error = null;
      _errorWasAppend = false;
    });
    try {
      final entries = query.isNotEmpty
          ? await widget.service.search(query)
          : null;
      final result = entries == null
          ? await widget.service.feed(
              feed,
              page: page ?? (append ? _feedPage + 2 : 1),
            )
          : null;
      if (!mounted || generation != _generation) return;
      final seen = _entries.map((entry) => entry.url).toSet();
      setState(() {
        _entries =
            entries ??
            (append
                ? [
                    ..._entries,
                    ...result!.entries.where((entry) => seen.add(entry.url)),
                  ]
                : result!.entries);
        _feedPage = result == null ? 0 : result.page - 1;
        _feedPages = result?.pages ?? 1;
      });
      if (!append && _scroll.hasClients) _scroll.jumpTo(0);
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = error;
          _errorWasAppend = append;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
        _scheduleAutoLoad();
      }
    }
  }

  void _handleScroll() {
    if (_scroll.hasClients && _scroll.position.extentAfter <= 360) {
      unawaited(_loadMore());
    }
  }

  Future<void> _loadMore() async {
    if (_busy || _error != null || _searched || _feedPage + 1 >= _feedPages) {
      return;
    }
    await _load(append: true);
  }

  Future<void> _retry() => _load(append: _errorWasAppend);

  Future<void> _showErrorDetails(Object error) => ui.AppDialogs.alert(
    context,
    title: context.l10n.operationFailed,
    message: '$error',
  );

  Widget _errorActions(Object error) => ui.TonalButtonGroup(
    size: ui.TonalButtonSize.compact,
    children: [
      ui.TonalButton(
        glyph: ui.AppGlyphs.refresh,
        label: context.l10n.retry,
        onPressed: _busy ? null : _retry,
      ),
      ui.TonalButton(
        glyph: ui.AppGlyphs.info,
        label: context.l10n.details,
        onPressed: () => _showErrorDetails(error),
      ),
    ],
  );

  void _scheduleAutoLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handleScroll();
    });
  }

  Future<void> _jump() async {
    final page = await ui.showPageJumpSheet(
      context,
      currentPage: _feedPage + 1,
      totalPages: _feedPages,
    );
    if (page != null && mounted) await _load(page: page);
  }

  Future<void> _details(OnlineFixEntry entry) => ui.showModalSideSheet<void>(
    context: context,
    builder: (_) => _OnlineFixDetailSheet(
      service: widget.service,
      entry: entry,
      onDownload: widget.onDownload,
      onInstall: widget.onInstall,
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: _results()),
      if (!_searched && _feedPages > 1)
        Positioned(
          left: 0,
          right: 0,
          bottom: 14,
          child: Center(
            child: ui.PageProgressCapsule(
              page: _feedPage + 1,
              totalPages: _feedPages,
              loading: _busy,
              onPressed: _jump,
            ),
          ),
        ),
    ],
  );

  Widget _results() {
    if (_busy && _entries.isEmpty) {
      return const Center(child: ui.CommonCircleLoading.page());
    }
    if (_entries.isEmpty) {
      if (_error case final error?) {
        return ui.NullStatus(
          label: context.l10n.operationFailed,
          illustration: ui.NullStatusIllustration.error,
          action: _errorActions(error),
        );
      }
      return ui.NullStatus(
        label: _searched
            ? context.l10n.noMatchingOnlineFixes
            : context.l10n.noOnlineFixesAvailable,
        illustration: ui.NullStatusIllustration.search,
      );
    }
    return ui.CommonScrollBar(
      controller: _scroll,
      child: ListView(
        controller: _scroll,
        padding: ui.CommonScrollBar.pageContentPadding(
          context,
          horizontal: 16,
          top: 12,
          bottom: _feedPages > 1 ? 80 : 24,
        ),
        children: [
          if (_error case final error?)
            ui.generateSection(
              items: [
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.warning, size: 20),
                  title: Text(context.l10n.operationFailed),
                  subtitle: Text(ui.appErrorText(context, error)),
                  trailing: _errorActions(error),
                ),
              ],
            ),
          ui.generateSection(
            title: _searched
                ? context.l10n.onlineFixes
                : widget.feed == OnlineFixFeed.popular
                ? context.l10n.popular
                : context.l10n.recentUpdates,
            items: [
              for (final entry in _entries)
                ui.DecorationListItem(
                  key: ValueKey('online-fix-${entry.url}'),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(ui.AppCorner.sm),
                    child: SizedBox(
                      width: 96,
                      height: 54,
                      child: OnlineCover(url: entry.coverUrl, height: 54),
                    ),
                  ),
                  title: Text(
                    entry.title,
                    key: ValueKey('online-fix-title-${entry.url}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      entry.tablet,
                      entry.version,
                      entry.updated,
                    ].where((value) => value.isNotEmpty).join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: () => _details(entry),
                  trailing: ui.CommonPopupBox(
                    targetBuilder: (open) => IconButton(
                      tooltip: context.l10n.fixActions,
                      onPressed: open,
                      icon: const ui.GlyphIcon(ui.AppGlyphs.more, size: 20),
                    ),
                    popupBuilder: (_) => ui.CommonPopupMenu(
                      items: [
                        ui.CommonPopupMenuItem(
                          label: context.l10n.details,
                          onPressed: () => unawaited(_details(entry)),
                        ),
                        ui.CommonPopupMenuItem(
                          label: context.l10n.sourcePage,
                          onPressed: () => launchUrl(
                            Uri.parse(entry.url),
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> showSpacewarSetupSheet(BuildContext context) =>
    ui.showModalSideSheet<void>(
      context: context,
      builder: (context) => ui.SideSheetScaffold(
        title: context.l10n.spacewar480,
        body: _spacewarContent(context),
      ),
    );

Widget _spacewarContent(BuildContext context) => ListView(
  padding: const EdgeInsets.fromLTRB(
    16,
    ui.SideSheetScaffold.headerHeight + 16,
    16,
    24,
  ),
  children: [
    ui.generateSection(
      items: [
        ui.DecorationListItem(
          leading: const ui.GlyphIcon(ui.AppGlyphs.connections, size: 20),
          title: Text(context.l10n.spacewar480Multiplayer),
          subtitle: Text(
            context
                .l10n
                .withAKernelThatSupportsOst480MultiplayerLaunchOptionsMapTheGameToSpacewarBothPlayersM,
          ),
        ),
      ],
    ),
    ui.generateSection(
      title: context.l10n.setup,
      items: [
        ui.DecorationListItem(
          leading: const ui.GlyphIcon(ui.AppGlyphs.info, size: 20),
          title: Text(
            context
                .l10n
                .message1RightClickTheGameInSteamAndOpenProperties2AddTheOptionBelowToLaunchOptions3St,
          ),
        ),
        ui.DecorationListItem(
          leading: const ui.GlyphIcon(ui.AppGlyphs.keyboard, size: 20),
          title: const SelectableText('-onlinefix'),
          trailing: ui.CommonMinIconButtonTheme(
            child: IconButton(
              tooltip: context.l10n.copyLaunchOption,
              icon: const ui.GlyphIcon(ui.AppGlyphs.copy, size: 18),
              onPressed: () =>
                  Clipboard.setData(const ClipboardData(text: '-onlinefix')),
            ),
          ),
        ),
        ui.DecorationListItem(
          title: const SelectableText('-onlinefix -realappid'),
          subtitle: Text(context.l10n.onlineFixRealAppIdDescription),
          trailing: IconButton(
            tooltip: context.l10n.copyLaunchOption,
            icon: const ui.GlyphIcon(ui.AppGlyphs.copy),
            onPressed: () => Clipboard.setData(
              const ClipboardData(text: '-onlinefix -realappid'),
            ),
          ),
        ),
      ],
      footer: context
          .l10n
          .requiresACompatibleKernelAndLobbyBasedGameOnlyOneSuchGameCanRunAtATime,
    ),
  ],
);

class _OnlineFixDetailSheet extends StatefulWidget {
  const _OnlineFixDetailSheet({
    required this.service,
    required this.entry,
    required this.onDownload,
    this.onInstall,
  });

  final OnlineFixService service;
  final OnlineFixEntry entry;
  final OnlineFixDownload? onInstall;
  final Future<void> Function(
    OnlineFixDetail detail,
    OnlineFixFile file,
    String referer,
  )
  onDownload;

  @override
  State<_OnlineFixDetailSheet> createState() => _OnlineFixDetailSheetState();
}

class _OnlineFixDetailSheetState extends State<_OnlineFixDetailSheet> {
  OnlineFixDetail? _detail;
  Object? _error;
  Object? _directoryError;
  String? _directoryErrorName;
  String? _directoryErrorUrl;
  int? _directoryErrorAncestor;
  List<OnlineFixFile> _files = [];
  final List<(String, String)> _directories = [];
  var _loadingFiles = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final detail = await widget.service.details(widget.entry.url);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _error = null;
        _directoryError = null;
        _files = detail.files;
        _directories.clear();
        if (detail.directoryUrl.isNotEmpty) {
          _directories.add((context.l10n.fixFiles, detail.directoryUrl));
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _directory(String name, String url, {int? ancestor}) async {
    if (_loadingFiles) return;
    setState(() => _loadingFiles = true);
    try {
      final files = await widget.service.listFiles(url);
      if (!mounted) return;
      setState(() {
        _files = files;
        if (ancestor == null) {
          _directories.add((name, url));
        } else {
          _directories.removeRange(ancestor + 1, _directories.length);
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _directoryError = error;
          _directoryErrorName = name;
          _directoryErrorUrl = url;
          _directoryErrorAncestor = ancestor;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingFiles = false);
    }
  }

  void _download(OnlineFixDetail detail, OnlineFixFile file) {
    final referer = _directories.last.$2;
    Navigator.of(context).pop();
    unawaited(widget.onDownload(detail, file, referer));
  }

  void _install(OnlineFixDetail detail, OnlineFixFile file) {
    final referer = _directories.last.$2;
    Navigator.of(context).pop();
    unawaited(widget.onInstall!(detail, file, referer));
  }

  Future<void> _showErrorDetails(Object error) => ui.AppDialogs.alert(
    context,
    title: context.l10n.operationFailed,
    message: '$error',
  );

  Widget _errorActions(Object error, VoidCallback retry) => ui.TonalButtonGroup(
    size: ui.TonalButtonSize.compact,
    children: [
      ui.TonalButton(
        glyph: ui.AppGlyphs.refresh,
        label: context.l10n.retry,
        onPressed: retry,
      ),
      ui.TonalButton(
        glyph: ui.AppGlyphs.info,
        label: context.l10n.details,
        onPressed: () => _showErrorDetails(error),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final downloadable = _files
        .where((file) => !file.isDirectory)
        .toList(growable: false);
    return ui.SideSheetScaffold(
      title: detail?.entry.title ?? widget.entry.title,
      actions: [
        ui.SideSheetHeaderButton(
          tooltip: context.l10n.sourcePage,
          onPressed: () => launchUrl(
            Uri.parse(widget.entry.url),
            mode: LaunchMode.externalApplication,
          ),
          icon: const ui.GlyphIcon(ui.AppGlyphs.openExternal, size: 22),
        ),
        ui.SideSheetHeaderButton(
          tooltip: context.l10n.downloadOnly,
          onPressed: detail == null || downloadable.length != 1 || _loadingFiles
              ? null
              : () => _download(detail, downloadable.single),
          icon: const ui.GlyphIcon(ui.AppGlyphs.cloudDownload, size: 22),
        ),
        if (widget.onInstall != null)
          ui.SideSheetHeaderButton(
            tooltip: context.l10n.patchDownloadAndInstall,
            onPressed:
                detail != null &&
                    !_loadingFiles &&
                    downloadable.length == 1 &&
                    supportsPatchArchive(
                      downloadable.single.name,
                      password: 'online-fix.me',
                    )
                ? () => _install(detail, downloadable.single)
                : null,
            icon: const ui.GlyphIcon(ui.AppGlyphs.checkCircle, size: 22),
          ),
      ],
      body: _error != null
          ? ui.NullStatus(
              label: context.l10n.operationFailed,
              illustration: ui.NullStatusIllustration.error,
              action: _errorActions(_error!, () {
                setState(() => _error = null);
                unawaited(_load());
              }),
            )
          : detail == null
          ? const Center(child: ui.CommonCircleLoading.page())
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                ui.SideSheetScaffold.headerHeight + 16,
                16,
                20 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                if (_directoryError case final error?)
                  ui.generateSection(
                    items: [
                      ui.DecorationListItem(
                        leading: const ui.GlyphIcon(
                          ui.AppGlyphs.warning,
                          size: 20,
                        ),
                        title: Text(context.l10n.operationFailed),
                        subtitle: Text(ui.appErrorText(context, error)),
                        trailing: _errorActions(error, () {
                          setState(() => _directoryError = null);
                          final name = _directoryErrorName;
                          final url = _directoryErrorUrl;
                          if (name != null && url != null) {
                            unawaited(
                              _directory(
                                name,
                                url,
                                ancestor: _directoryErrorAncestor,
                              ),
                            );
                          }
                        }),
                      ),
                    ],
                  ),
                if (detail.entry.coverUrl.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(ui.AppCorner.xl),
                    child: OnlineCover(url: detail.entry.coverUrl, height: 210),
                  ),
                ui.generateSection(
                  title: context.l10n.details,
                  items: [
                    if (detail.entry.version.isNotEmpty)
                      ui.DecorationListItem(
                        leading: const ui.GlyphIcon(
                          ui.AppGlyphs.code,
                          size: 20,
                        ),
                        title: Text(context.l10n.versionLabel),
                        subtitle: Text(
                          detail.entry.version,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (detail.entry.tablet.isNotEmpty)
                      ui.DecorationListItem(
                        leading: const ui.GlyphIcon(
                          ui.AppGlyphs.appsList,
                          size: 20,
                        ),
                        title: Text(context.l10n.platformLabel),
                        trailing: Text(detail.entry.tablet),
                      ),
                    if (detail.entry.updated.isNotEmpty)
                      ui.DecorationListItem(
                        leading: const ui.GlyphIcon(
                          ui.AppGlyphs.clock,
                          size: 20,
                        ),
                        title: Text(context.l10n.updatedLabel),
                        trailing: Text(detail.entry.updated),
                      ),
                    ui.DecorationListItem(
                      leading: const ui.GlyphIcon(ui.AppGlyphs.lock, size: 20),
                      title: Text(context.l10n.archivePasswordOnlineFixMe),
                      trailing: ui.CommonMinIconButtonTheme(
                        child: IconButton(
                          tooltip: context.l10n.copyPassword,
                          onPressed: () => Clipboard.setData(
                            const ClipboardData(text: 'online-fix.me'),
                          ),
                          icon: const ui.GlyphIcon(ui.AppGlyphs.copy, size: 18),
                        ),
                      ),
                    ),
                  ],
                ),
                if (detail.instructions.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  ui.ExpandableTextCard(
                    title: context.l10n.instructionsOriginalText,
                    text: detail.instructions,
                    expandLabel: context.l10n.showMore,
                    collapseLabel: context.l10n.showLess,
                  ),
                ],
                if (_directories.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  if (_directories.length > 1) ...[
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (
                          var index = 0;
                          index < _directories.length;
                          index++
                        )
                          ui.TonalChip(
                            label: _directories[index].$1,
                            color: index == _directories.length - 1
                                ? context.colorScheme.primary.opacity15
                                : context.colorScheme.surfaceContainerHighest,
                            foregroundColor: index == _directories.length - 1
                                ? context.colorScheme.primary
                                : context.colorScheme.onSurfaceVariant,
                            onPressed:
                                _loadingFiles ||
                                    index == _directories.length - 1
                                ? null
                                : () => _directory(
                                    _directories[index].$1,
                                    _directories[index].$2,
                                    ancestor: index,
                                  ),
                          ),
                      ],
                    ),
                    ui.generateSection(
                      items: [
                        ui.DecorationListItem(
                          leading: const ui.GlyphIcon(
                            ui.AppGlyphs.undo,
                            size: 20,
                          ),
                          title: Text(context.l10n.parentFolder),
                          onPressed: _loadingFiles
                              ? null
                              : () {
                                  final index = _directories.length - 2;
                                  unawaited(
                                    _directory(
                                      _directories[index].$1,
                                      _directories[index].$2,
                                      ancestor: index,
                                    ),
                                  );
                                },
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  ui.CollapsibleSection(
                    label: context.l10n.fixFiles,
                    itemCount: _files.length,
                    loading: _loadingFiles,
                    initiallyExpanded: true,
                    itemBuilder: (context, index) {
                      final file = _files[index];
                      return ui.DecorationListItem(
                        key: ValueKey('online-fix-file-${file.url}'),
                        leading: ui.GlyphIcon(
                          file.isDirectory
                              ? ui.AppGlyphs.resources
                              : ui.AppGlyphs.importFile,
                          size: 20,
                        ),
                        title: Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (file.size.isNotEmpty || file.updated.isNotEmpty)
                              Text(
                                [
                                  file.updated,
                                  file.size,
                                ].where((item) => item.isNotEmpty).join(' · '),
                              ),
                            if (!file.isDirectory) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  ui.TonalButton(
                                    key: ValueKey(
                                      'online-fix-download-${file.url}',
                                    ),
                                    size: ui.TonalButtonSize.compact,
                                    label: context.l10n.downloadOnly,
                                    onPressed: _loadingFiles
                                        ? null
                                        : () => _download(detail, file),
                                  ),
                                  if (widget.onInstall != null &&
                                      supportsPatchArchive(
                                        file.name,
                                        password: 'online-fix.me',
                                      ))
                                    ui.TonalButton(
                                      key: ValueKey(
                                        'online-fix-install-${file.url}',
                                      ),
                                      size: ui.TonalButtonSize.compact,
                                      label:
                                          context.l10n.patchDownloadAndInstall,
                                      onPressed: _loadingFiles
                                          ? null
                                          : () => _install(detail, file),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                        onPressed: file.isDirectory && !_loadingFiles
                            ? () => _directory(file.name, file.url)
                            : null,
                        trailing: file.isDirectory
                            ? const ui.GlyphIcon(
                                ui.AppGlyphs.chevronForward,
                                size: 18,
                              )
                            : null,
                      );
                    },
                  ),
                  if (!_loadingFiles && _files.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        context.l10n.noFixFilesAreAvailableInThisDirectory,
                        style: context.listSubtitleStyle,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    context
                        .l10n
                        .filesAndInstructionsAreSavedInASeparateFolderForEachGame,
                    style: context.listSubtitleStyle,
                  ),
                ],
              ],
            ),
    );
  }
}
