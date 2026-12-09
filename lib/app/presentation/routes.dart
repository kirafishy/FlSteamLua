import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

enum AppPageMotion { slide, fade, none }

class AppPageMotionScope extends InheritedWidget {
  const AppPageMotionScope({
    super.key,
    required this.motion,
    required super.child,
  });

  final AppPageMotion motion;

  static AppPageMotion of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AppPageMotionScope>()
          ?.motion ??
      AppPageMotion.fade;

  @override
  bool updateShouldNotify(AppPageMotionScope oldWidget) =>
      motion != oldWidget.motion;
}

Route<T> buildAppPageRoute<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool reduceMotion = false,
  RouteSettings? settings,
}) {
  final motion = AppPageMotionScope.of(context);
  final reduced =
      reduceMotion ||
      MediaQuery.disableAnimationsOf(context) ||
      motion == AppPageMotion.none;
  if (!reduced && motion == AppPageMotion.slide) {
    return CardPageRoute<T>(builder: builder, settings: settings);
  }
  return FadePageRoute<T>(
    builder: builder,
    settings: settings,
    reduceMotion: reduced,
  );
}
