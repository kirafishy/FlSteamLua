import 'package:prism_ui/prism_ui.dart';
import 'package:prism_ui/icons/icons.dart';

import 'icons.dart';

enum AppIllustration implements Illustration {
  data(AppGlyphs.resources),
  search(Glyphs.search),
  lua(AppGlyphs.profiles),
  steam(AppGlyphs.appsList),
  achievement(AppGlyphs.star),
  error(AppGlyphs.error);

  const AppIllustration(this.glyph);
  @override
  final Glyph glyph;
  @override
  bool get isError => this == error;
}
