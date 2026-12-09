import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

class TestApp extends StatelessWidget {
  const TestApp({
    super.key,
    this.navigatorKey,
    this.home,
    this.onGenerateRoute,
    this.builder,
    this.theme,
    this.darkTheme,
    this.themeMode = ThemeMode.system,
    this.locale = const Locale('en'),
    this.localizationsDelegates = appLocalizationsDelegates,
    this.supportedLocales = AppLocalizations.supportedLocales,
    this.textScale,
    this.liquidGlass,
    this.isMobile = false,
    this.themeTransitionBuilder,
    this.scrollBehavior,
    this.directionality,
    this.disableThemeTransition = false,
  });

  final GlobalKey<NavigatorState>? navigatorKey;
  final Widget? home;
  final RouteFactory? onGenerateRoute;
  final TransitionBuilder? builder;
  final ThemeData? theme;
  final ThemeData? darkTheme;
  final ThemeMode themeMode;
  final Locale? locale;
  final Iterable<LocalizationsDelegate<dynamic>> localizationsDelegates;
  final Iterable<Locale> supportedLocales;
  final double? textScale;
  final LiquidGlassQuality? liquidGlass;
  final bool isMobile;
  final TransitionBuilder? themeTransitionBuilder;
  final ScrollBehavior? scrollBehavior;
  final TextDirection? directionality;
  final bool disableThemeTransition;

  @override
  Widget build(BuildContext context) => PrismApp(
    navigatorKey: navigatorKey,
    home: home,
    onGenerateRoute: onGenerateRoute,
    theme: theme,
    darkTheme: darkTheme,
    themeMode: themeMode,
    locale: locale,
    localizationsDelegates: localizationsDelegates,
    supportedLocales: supportedLocales,
    textScale: textScale,
    liquidGlass: liquidGlass,
    themeTransitionBuilder: disableThemeTransition
        ? (_, child) => child ?? const SizedBox.shrink()
        : themeTransitionBuilder,
    debugShowCheckedModeBanner: false,
    builder: (context, child) => LayoutBuilder(
      builder: (context, constraints) => ViewScope(
        size: constraints.biggest,
        isMobile: isMobile,
        child: ScrollConfiguration(
          behavior: scrollBehavior ?? ScrollConfiguration.of(context),
          child: Builder(
            builder: (context) {
              final content =
                  (builder?.call(context, child) ?? child) ??
                  child ??
                  const SizedBox.shrink();
              final directionality = this.directionality;
              return directionality == null
                  ? content
                  : Directionality(
                      textDirection: directionality,
                      child: content,
                    );
            },
          ),
        ),
      ),
    ),
  );
}

/// A bounded, themed page surface for mounting a widget without another page
/// scaffold. Real page tests should mount the page's own Flapp scaffold.
class TestPage extends StatelessWidget {
  const TestPage({super.key, required this.child, this.color});

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: Surface(
      color: color ?? Theme.of(context).scaffoldBackgroundColor,
      child: child,
    ),
  );
}
