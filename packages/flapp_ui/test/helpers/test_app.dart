import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'localizations.dart';

export 'localizations.dart';

class TestApp extends StatelessWidget {
  const TestApp({
    super.key,
    this.home,
    this.theme,
    this.locale = const Locale('en'),
  });

  final Widget? home;
  final ThemeData? theme;
  final Locale? locale;

  @override
  Widget build(BuildContext context) => PrismApp(
    home: home,
    theme: theme,
    locale: locale,
    localizationsDelegates: testLocalizationsDelegates,
    supportedLocales: testSupportedLocales,
    debugShowCheckedModeBanner: false,
    builder: (context, child) => LayoutBuilder(
      builder: (context, constraints) => ViewScope(
        size: constraints.biggest,
        isMobile: false,
        child: child ?? const SizedBox.shrink(),
      ),
    ),
  );
}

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
