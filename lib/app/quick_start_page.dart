import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';
import 'package:path/path.dart' as p;

import '../core/system_appearance.dart';
import '../features/content_sources/content_sources_page.dart';
import '../features/cloud/cloud_redirect_plugin_page.dart';
import '../features/cloud/cloud_service.dart';
import '../features/cloud/cloud_storage_page.dart';
import '../features/cloud/cloud_workflows.dart';
import '../features/kernel/kernel_settings_page.dart';
import '../features/kernel/kernel_install_paths.dart';
import '../features/library/lua_directories.dart';
import '../features/library/lua_directories_page.dart';
import '../features/network/network_settings_page.dart';
import '../ui/localization.dart';
import '../ui/ui.dart' as ui;
import 'app_services.dart';
import 'app_window_header.dart';
import 'library_page.dart' show importLibraryFiles;
import 'settings_page.dart' show SteamFilesPage;
import 'theme_settings_page.dart';
import 'widgets.dart';

/// Owns the desktop caption and setup routes before the main shell is mounted.
class QuickStartWindow extends StatelessWidget {
  const QuickStartWindow({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        AppWindowHeader(services: services),
        Expanded(
          child: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) =>
                  QuickStartPage(services: services, firstRun: true),
            ),
          ),
        ),
      ],
    ),
  );
}

class QuickStartPage extends StatefulWidget {
  const QuickStartPage({
    super.key,
    required this.services,
    this.firstRun = false,
  });

  final AppServices services;
  final bool firstRun;

  @override
  State<QuickStartPage> createState() => _QuickStartPageState();
}

class _QuickStartPageState extends State<QuickStartPage>
    with SingleTickerProviderStateMixin {
  int _step = 0;
  bool _leaving = false;
  bool _reading = true;
  bool _steamAvailable = false;
  bool _entranceStarted = false;
  bool _entranceFinished = false;
  String? _luaDirectory;
  final _scroll = ScrollController();
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 760),
  )..addStatusListener(_onEntranceStatus);
  late final CurvedAnimation _pageReveal = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(.28, 1, curve: Curves.easeOutCubic),
  );
  late final CurvedAnimation _introFade = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(.62, 1, curve: Curves.easeInOutCubic),
  );
  late final CurvedAnimation _brandEnter = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0, .42, curve: Curves.easeOutCubic),
  );
  late final CurvedAnimation _titleEnter = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(.12, .58, curve: Curves.easeOutCubic),
  );
  late final CurvedAnimation _glowDrift = CurvedAnimation(
    parent: _entrance,
    curve: Curves.easeInOut,
  );

  AppServices get services => widget.services;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshConfiguration());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entranceStarted) return;
    _entranceStarted = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _entranceFinished = true;
      _entrance.value = 1;
    } else {
      unawaited(_entrance.forward());
    }
  }

  void _onEntranceStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _entranceFinished) return;
    setState(() => _entranceFinished = true);
  }

  Future<void> _refreshConfiguration() async {
    try {
      final steamPath = services.settings.steamPath;
      final available =
          steamPath.isNotEmpty &&
          await File(p.join(steamPath, 'steam.exe')).exists();
      final lua = available
          ? LuaDirectories(
              steamPath,
              configRoot: kernelInstallRootOf(services.settings),
            ).read().first
          : null;
      await services.kernel.loadLocal();
      await services.cloud.refresh(includeRemote: false);
      if (!mounted) return;
      setState(() {
        _steamAvailable = available;
        _luaDirectory = lua;
      });
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(
      ui.buildAppPageRoute<void>(
        builder: (_) => page,
        reduceMotion: MediaQuery.disableAnimationsOf(context),
      ),
    );
    if (mounted) await _refreshConfiguration();
  }

  void _set(String key, Object value) =>
      unawaited(showAction(context, () => services.settings.set(key, value)));

  @override
  void dispose() {
    _scroll.dispose();
    _pageReveal.dispose();
    _introFade.dispose();
    _brandEnter.dispose();
    _titleEnter.dispose();
    _glowDrift.dispose();
    _entrance
      ..removeStatusListener(_onEntranceStatus)
      ..dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    try {
      await services.settings.set('quickStartDismissed', true);
      if (mounted && !widget.firstRun) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Widget _setupCard({
    required String id,
    required ui.Glyph glyph,
    required String title,
    String? description,
    Widget? content,
    VoidCallback? onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    return ui.DashboardBlock(
      key: ValueKey('quick-start-$id'),
      radius: 22,
      padding: const EdgeInsets.all(18),
      onTap: onPressed,
      semanticLabel: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: ui.GlyphIcon(
                  glyph,
                  size: 21,
                  color: colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ui.AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    if (description case final value?) ...[
                      const SizedBox(height: 3),
                      Text(
                        value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ui.AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              if (onPressed != null) ...[
                const SizedBox(width: 6),
                ui.GlyphIcon(
                  ui.AppGlyphs.chevronForward,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ],
          ),
          if (content != null) ...[const SizedBox(height: 14), content],
        ],
      ),
    );
  }

  Widget _cardGrid(
    List<Widget> cards, {
    required int columns,
    required double tileHeight,
  }) {
    const gap = 14.0;
    final rows = (cards.length / columns).ceil();
    return SizedBox(
      height: rows * tileHeight + (rows - 1) * gap,
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: cards.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          mainAxisExtent: tileHeight,
        ),
        itemBuilder: (_, index) => cards[index],
      ),
    );
  }

  Widget _nestedActionRow({
    required String id,
    required ui.Glyph glyph,
    required String title,
    required String description,
    required VoidCallback? onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('quick-start-$id'),
        borderRadius: BorderRadius.circular(16),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              ui.GlyphIcon(glyph, size: 20, color: colors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: ui.AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    Text(
                      description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ui.AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ui.GlyphIcon(
                ui.AppGlyphs.chevronForward,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _appearance() {
    final settings = services.settings;
    final texts = context.l10n;
    return _cardGrid(
      [
        _setupCard(
          id: 'language',
          glyph: ui.AppGlyphs.profiles,
          title: texts.displayLanguage,
          content: ui.SegmentedControl<Locale>(
            key: const ValueKey('quick-start-language'),
            segments: [
              for (final locale in AppLocalizations.supportedLocales)
                (locale, lookupAppLocalizations(locale).languageName),
            ],
            value: resolveAppLocale(settings.language),
            onChanged: (locale) => _set('language', locale.toLanguageTag()),
          ),
        ),
        _setupCard(
          id: 'theme-mode',
          glyph: ui.AppGlyphs.paintbrush,
          title: texts.themeMode,
          content: ui.SegmentedControl<String>(
            key: const ValueKey('quick-start-theme-mode'),
            segments: [
              ('system', texts.followSystem),
              ('light', texts.light),
              ('dark', texts.dark),
            ],
            value: settings.theme,
            onChanged: (value) => _set('theme', value),
          ),
        ),
        _setupCard(
          id: 'colors',
          glyph: ui.AppGlyphs.paintbrush,
          title: texts.themeColor,
          content: ThemeColorSwatches(
            key: const ValueKey('quick-start-colors'),
            colors: settings.themeColors.isEmpty
                ? defaultThemeColors
                : settings.themeColors,
            selected: settings.themeFollowSystem ? null : settings.themeSeed,
            systemColor: Color(systemAccentColor()),
            onSelect: (color) => unawaited(
              showAction(context, () async {
                if (color != null) await settings.set('themeSeed', color);
                await settings.set('themeFollowSystem', color == null);
              }),
            ),
          ),
        ),
        _setupCard(
          id: 'sidebar-style',
          glyph: ui.AppGlyphs.dashboard,
          title: texts.navigationBarStyle,
          content: Column(
            children: [
              ui.SegmentedControl<bool>(
                key: const ValueKey('quick-start-sidebar-style'),
                segments: [(false, texts.docked), (true, texts.floating)],
                value: settings.sidebarFloating,
                onChanged: (value) => _set('sidebarFloating', value),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: Text(texts.expandedSidebar)),
                  Switch(
                    key: const ValueKey('quick-start-expanded-sidebar'),
                    value: settings.sidebarExpanded,
                    onChanged: (value) => _set('sidebarExpanded', value),
                  ),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('quick-start-more-theme'),
                  onPressed: () => _open(ThemeSettingsPage(settings: settings)),
                  child: Text(texts.quickStartMoreAppearance),
                ),
              ),
            ],
          ),
        ),
      ],
      columns: 2,
      tileHeight: 258,
    );
  }

  Widget _folders() {
    final texts = context.l10n;
    return _cardGrid(
      [
        _setupCard(
          id: 'steam',
          glyph: ui.AppGlyphs.resources,
          title: texts.steamInstallationFolder,
          description: services.settings.steamPath.isEmpty
              ? texts.notConfigured
              : services.settings.steamPath,
          onPressed: () => _open(SteamFilesPage(services: services)),
        ),
        _setupCard(
          id: 'lua',
          glyph: ui.AppGlyphs.code,
          title: texts.luaDirectories,
          description:
              _luaDirectory ?? texts.selectYourSteamFolderInSettingsFirst,
          onPressed: !_steamAvailable
              ? null
              : () => _open(
                  LuaDirectoriesPage(
                    steamPath: services.settings.steamPath,
                    configRoot: kernelInstallRootOf(services.settings),
                    onSaved: () async {
                      await services.library.scan();
                      await services.lanTransfer.refreshDirectories();
                    },
                  ),
                ),
        ),
      ],
      columns: 1,
      tileHeight: 154,
    );
  }

  Widget _prepare() {
    final texts = context.l10n;
    final kernel = services.kernel.installed;
    final cloud = services.cloud.status;
    final sources = services.contentSources.sources
        .where((source) => source.enabled && source.configurationComplete)
        .length;
    final activeStorage = services.cloud.storage(
      services.cloud.activeStorageId,
    );
    final pluginState = !cloud.pluginInstalled
        ? texts.notInstalled
        : [
            if (cloud.enabled) texts.configurationEnabled else texts.disabled,
            if (!cloud.coreReady) texts.cloudCoreMissing,
            if (cloud.pendingRestart) texts.cloudPendingRestart,
            texts.cloudNotRuntimeVerified,
          ].join(' · ');
    return _cardGrid(
      [
        _setupCard(
          id: 'kernel',
          glyph: ui.AppGlyphs.memory,
          title: texts.openSteamtoolCore,
          description: !_steamAvailable
              ? texts.selectYourSteamFolderInSettingsFirst
              : kernel.installed
              ? '${kernel.version ?? texts.unknownVersion} · ${kernel.enabled ? texts.configurationEnabled : texts.disabled}'
              : texts.notInstalled,
          onPressed: !_steamAvailable
              ? null
              : () => _open(
                  KernelSettingsPage(
                    service: services.kernel,
                    tasks: services.tasks,
                    settings: services.settings,
                    steamProcess: services.library.processActions,
                  ),
                ),
        ),
        _setupCard(
          id: 'sources',
          glyph: ui.AppGlyphs.link,
          title: texts.contentSources,
          description: texts.quickStartSources(sources),
          onPressed: () => _open(
            ContentSourcesPage(
              registry: services.contentSources,
              tasks: services.tasks,
              onImportLocal: () => importLibraryFiles(context, services),
            ),
          ),
        ),
        _setupCard(
          id: 'network',
          glyph: ui.AppGlyphs.vpn,
          title: texts.networkAndDownloadSources,
          description: texts.quickStartNetworkHint,
          onPressed: () => _open(
            NetworkSettingsPage(
              settings: services.settings,
              tasks: services.tasks,
            ),
          ),
        ),
        _setupCard(
          id: 'cloud',
          glyph: ui.AppGlyphs.cloudSync,
          title: texts.cloudSaves,
          content: Column(
            children: [
              _nestedActionRow(
                id: 'cloud-plugin',
                glyph: ui.AppGlyphs.cloudSync,
                title: texts.cloudRedirectPlugin,
                description: !_steamAvailable
                    ? texts.selectYourSteamFolderInSettingsFirst
                    : pluginState,
                onPressed: !_steamAvailable
                    ? null
                    : () => _open(
                        CloudRedirectPluginPage(
                          service: services.cloud,
                          tasks: services.tasks,
                          steamProcess: services.library.processActions,
                        ),
                      ),
              ),
              Divider(
                height: 1,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              _nestedActionRow(
                id: 'cloud-storage',
                glyph: ui.AppGlyphs.cloudDownload,
                title: texts.cloudStorages,
                description:
                    '${texts.cloudActiveTarget}: ${activeStorage.name} · ${cloudProviderName(context, activeStorage.provider)}',
                onPressed: () => _open(
                  CloudStoragePage(
                    service: services.cloud,
                    tasks: services.tasks,
                    steam: services.library.processActions,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      columns: 2,
      tileHeight: 220,
    );
  }

  List<String> _stepTitles(AppLocalizations texts) => [
    texts.quickStartAppearance,
    texts.quickStartFolders,
    texts.quickStartPrepare,
  ];

  List<String> _stepHeadings(AppLocalizations texts) => [
    texts.quickStartAppearanceTitle,
    texts.quickStartFoldersTitle,
    texts.quickStartPrepareTitle,
  ];

  List<String> _stepDescriptions(AppLocalizations texts) => [
    texts.quickStartAppearanceHint,
    texts.quickStartFoldersHint,
    texts.quickStartPrepareHint,
  ];

  void _goToStep(int value) {
    if (_leaving || value < 0 || value > 2 || value == _step) return;
    setState(() => _step = value);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _stepHeading(String title, String description) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: ui.AppTextStyle.title1.of(context, emphasized: true),
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: ui.AppTextStyle.callout
              .of(context)
              .copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _stepProgress(List<String> titles) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var index = 0; index < titles.length; index++)
          Expanded(
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                end: index == titles.length - 1 ? 0 : 12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedContainer(
                    key: ValueKey('quick-start-progress-$index'),
                    height: 4,
                    duration: const Duration(milliseconds: 200),
                    decoration: BoxDecoration(
                      color: index <= _step
                          ? colors.primary
                          : colors.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    titles[index],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui.AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: index == _step
                              ? colors.primary
                              : colors.onSurfaceVariant,
                          fontWeight: index == _step
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _quickStartToolbarTitle(
    AppLocalizations texts, {
    required VoidCallback? onBack,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ui.CommonToolbarGroup(
        children: [
          ui.DashboardIconButton(
            key: const ValueKey('quick-start-back'),
            glyph: ui.AppGlyphs.chevronBack,
            tooltip: texts.quickStartBack,
            onPressed: onBack,
          ),
        ],
      ),
      const SizedBox(width: 10),
      ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Image.asset('assets/branding/app.png', width: 30, height: 30),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          texts.quickStartBrand,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: ui.AppTextStyle.pageTitle.of(context),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      services.settings,
      services.kernel,
      services.contentSources,
      services.cloud,
    ]),
    builder: (context, _) {
      final texts = context.l10n;
      final titles = _stepTitles(texts);
      final headings = _stepHeadings(texts);
      final descriptions = _stepDescriptions(texts);
      final colors = Theme.of(context).colorScheme;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final stepContent = Column(
        key: ValueKey('quick-start-step-$_step'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _stepHeading(headings[_step], descriptions[_step]),
          const SizedBox(height: 24),
          LayoutBuilder(
            builder: (context, constraints) {
              final cards = switch (_step) {
                0 => _appearance(),
                1 => _folders(),
                _ => _prepare(),
              };
              final illustration = _QuickStartIllustration(
                key: ValueKey('quick-start-illustration-$_step'),
                step: _step,
              );
              if (constraints.maxWidth >= 940) {
                final visual = SizedBox(
                  width: 320,
                  height: _step == 0 ? 500 : 380,
                  child: illustration,
                );
                final settings = Flexible(child: cards);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: _step.isEven
                      ? [visual, const SizedBox(width: 36), settings]
                      : [settings, const SizedBox(width: 36), visual],
                );
              }
              final visual = SizedBox(
                height: _step == 0 ? 220 : 190,
                child: illustration,
              );
              return Column(
                children: _step.isEven
                    ? [visual, const SizedBox(height: 20), cards]
                    : [cards, const SizedBox(height: 20), visual],
              );
            },
          ),
        ],
      );
      final page = ui.CommonScaffold(
        titleWidget: _quickStartToolbarTitle(
          texts,
          onBack: _leaving || _step == 0 ? null : () => _goToStep(_step - 1),
        ),
        actions: [
          ui.DashboardIconButton(
            key: ValueKey(
              _step == titles.length - 1
                  ? 'quick-start-finish'
                  : 'quick-start-next',
            ),
            glyph: _step == titles.length - 1
                ? ui.AppGlyphs.check
                : ui.AppGlyphs.chevronForward,
            tooltip: _step == titles.length - 1
                ? (widget.firstRun ? texts.quickStartEnter : texts.done)
                : texts.quickStartNext,
            onPressed: _leaving
                ? null
                : _step == titles.length - 1
                ? _finish
                : () => _goToStep(_step + 1),
          ),
          ui.DashboardIconButton(
            key: const ValueKey('quick-start-skip'),
            glyph: ui.AppGlyphs.skipForward,
            tooltip: texts.quickStartSkip,
            onPressed: _leaving ? null : _finish,
          ),
        ],
        backgroundColor: colors.surface,
        body: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      colors.surface,
                      Color.lerp(colors.surface, colors.primaryContainer, .16)!,
                      colors.surface,
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: ui.pageContentTopInset),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1160),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 20, 32, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(child: _stepProgress(titles)),
                            const SizedBox(width: 20),
                            Text(
                              texts.quickStartStep(_step + 1, titles.length),
                              style: ui.AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Expanded(
                          child: ui.CommonScrollBar(
                            controller: _scroll,
                            child: SingleChildScrollView(
                              controller: _scroll,
                              padding: ui.CommonScrollBar.pageContentPadding(
                                context,
                                horizontal: 0,
                                top: 8,
                                bottom: 20,
                              ),
                              child: AnimatedSwitcher(
                                duration: reduceMotion
                                    ? Duration.zero
                                    : const Duration(milliseconds: 260),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                layoutBuilder: (current, previous) =>
                                    Stack(children: [...previous, ?current]),
                                transitionBuilder: (child, animation) =>
                                    FadeTransition(
                                      opacity: animation,
                                      child: SlideTransition(
                                        position: animation.drive(
                                          Tween(
                                            begin: const Offset(0, .025),
                                            end: Offset.zero,
                                          ),
                                        ),
                                        child: child,
                                      ),
                                    ),
                                child: stepContent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_reading)
              const Positioned(
                top: ui.pageToolbarHeight,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      );

      return Stack(
        fit: StackFit.expand,
        children: [
          AbsorbPointer(
            absorbing: !_entranceFinished,
            child: FadeTransition(
              opacity: _pageReveal,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, .012),
                  end: Offset.zero,
                ).animate(_pageReveal),
                child: page,
              ),
            ),
          ),
          if (!_entranceFinished)
            FadeTransition(
              key: const ValueKey('quick-start-entry-animation'),
              opacity: ReverseAnimation(_introFade),
              child: _QuickStartEntry(
                brand: texts.quickStartBrand,
                title: texts.quickStart,
                brandAnimation: _brandEnter,
                titleAnimation: _titleEnter,
                glowAnimation: _glowDrift,
              ),
            ),
        ],
      );
    },
  );
}

class _QuickStartIllustration extends StatefulWidget {
  const _QuickStartIllustration({super.key, required this.step});

  final int step;

  @override
  State<_QuickStartIllustration> createState() =>
      _QuickStartIllustrationState();
}

class _QuickStartIllustrationState extends State<_QuickStartIllustration>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = .5;
    } else {
      unawaited(_controller.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (shape, glyph, accent, smallShape) = switch (widget.step) {
      0 => (
        MaterialShapes.sunny,
        ui.AppGlyphs.paintbrush,
        colors.primary,
        MaterialShapes.flower,
      ),
      1 => (
        MaterialShapes.cookie12Sided,
        ui.AppGlyphs.resources,
        colors.secondary,
        MaterialShapes.cookie6Sided,
      ),
      _ => (
        MaterialShapes.softBurst,
        ui.AppGlyphs.layers,
        colors.tertiary,
        MaterialShapes.cookie9Sided,
      ),
    };
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final phase = _controller.value * math.pi * 2;
        final float = math.sin(phase) * 8;
        final rotation = math.sin(phase) * .035;
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            Transform.translate(
              offset: Offset(-92, 76 + float * .4),
              child: Transform.rotate(
                angle: -.16 + rotation,
                child: ui.ShapeBadge(
                  shape: smallShape,
                  color: colors.secondaryContainer.withValues(alpha: .78),
                  size: 78,
                  child: ui.GlyphIcon(
                    ui.AppGlyphs.sparkle,
                    size: 26,
                    color: colors.onSecondaryContainer,
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: Offset(82, -72 - float * .35),
              child: Transform.rotate(
                angle: .18 - rotation,
                child: ui.ShapeBadge(
                  shape: MaterialShapes.cookie6Sided,
                  color: colors.tertiaryContainer.withValues(alpha: .7),
                  size: 62,
                  child: ui.GlyphIcon(
                    ui.AppGlyphs.check,
                    size: 22,
                    color: colors.onTertiaryContainer,
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: Offset(0, float),
              child: Transform.rotate(
                angle: rotation,
                child: ui.ShapeBadge(
                  shape: shape,
                  color: Color.lerp(accent, colors.primaryContainer, .35)!,
                  size: 196,
                  rotation: .06,
                  ring: BorderSide(
                    color: accent.withValues(alpha: .2),
                    width: 1.5,
                  ),
                  child: ui.GlyphIcon(
                    glyph,
                    size: 72,
                    fill: .08,
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _QuickStartEntry extends StatelessWidget {
  const _QuickStartEntry({
    required this.brand,
    required this.title,
    required this.brandAnimation,
    required this.titleAnimation,
    required this.glowAnimation,
  });

  final String brand;
  final String title;
  final Animation<double> brandAnimation;
  final Animation<double> titleAnimation;
  final Animation<double> glowAnimation;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final glowStrength = dark ? .34 : .20;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            key: const ValueKey('quick-start-entry-background'),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? [
                        colors.surface,
                        colors.surfaceContainer,
                        colors.surfaceContainerHigh,
                      ]
                    : [
                        colors.surfaceContainerLowest,
                        colors.surface,
                        Color.lerp(
                          colors.surface,
                          colors.primaryContainer,
                          .24,
                        )!,
                      ],
              ),
            ),
          ),
          AnimatedBuilder(
            animation: glowAnimation,
            builder: (context, _) {
              final drift = glowAnimation.value;
              return Stack(
                fit: StackFit.expand,
                children: [
                  _QuickStartGlow(
                    alignment: Alignment(-.86 + drift * .08, -.68),
                    color: colors.primary,
                    size: 270,
                    strength: glowStrength,
                  ),
                  _QuickStartGlow(
                    alignment: Alignment(.92, -.08 + drift * .06),
                    color: colors.tertiary,
                    size: 310,
                    strength: glowStrength * .8,
                  ),
                  _QuickStartGlow(
                    alignment: Alignment(-.32, 1.05 - drift * .07),
                    color: colors.secondary,
                    size: 350,
                    strength: glowStrength * .7,
                  ),
                ],
              );
            },
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ui.FadeScaleEnterTransition(
                  animation: brandAnimation,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 68,
                        height: 68,
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: colors.outlineVariant.withValues(alpha: .65),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: colors.primary.withValues(
                                alpha: dark ? .24 : .12,
                              ),
                              blurRadius: dark ? 54 : 38,
                              spreadRadius: dark ? 4 : 1,
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(15),
                          child: Image.asset('assets/branding/app.png'),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text(
                        brand,
                        style: ui.AppTextStyle.title1
                            .of(context, emphasized: true)
                            .copyWith(
                              color: colors.onSurface,
                              letterSpacing: -.6,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                ui.FadeSlideEnterTransition(
                  animation: titleAnimation,
                  axis: Axis.vertical,
                  distance: 18,
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: ui.AppTextStyle.display
                        .of(context, emphasized: true)
                        .copyWith(color: colors.primary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickStartGlow extends StatelessWidget {
  const _QuickStartGlow({
    required this.alignment,
    required this.color,
    required this.size,
    required this.strength,
  });

  final Alignment alignment;
  final Color color;
  final double size;
  final double strength;

  @override
  Widget build(BuildContext context) => Align(
    alignment: alignment,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: strength),
            color.withValues(alpha: 0),
          ],
        ),
      ),
    ),
  );
}
