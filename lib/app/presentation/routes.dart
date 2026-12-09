import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

Route<T> buildAppPageRoute<T>({
  required WidgetBuilder builder,
  bool reduceMotion = false,
  RouteSettings? settings,
}) => FadePageRoute<T>(
  builder: builder,
  settings: settings,
  reduceMotion: reduceMotion,
);
