import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../../core/settings_store.dart';
import '../network/cover_cache.dart';

/// Loads only when a visible achievement row mounts, retaining the disk cache.
class AchievementIcon extends StatefulWidget {
  const AchievementIcon({
    super.key,
    required this.settings,
    required this.url,
    required this.achieved,
    this.client,
  });

  final SettingsStore settings;
  final String? url;
  final bool achieved;
  final http.Client? client;

  @override
  State<AchievementIcon> createState() => _AchievementIconState();
}

class _AchievementIconState extends State<AchievementIcon> {
  late CoverCache _cache;
  late Future<CachedCover?> _image;

  @override
  void initState() {
    super.initState();
    _cache = CoverCache(widget.settings, client: widget.client);
    _load();
  }

  void _load() {
    final url = widget.url;
    _image = _cache.first(url == null || url.isEmpty ? const [] : [url]);
  }

  @override
  void didUpdateWidget(AchievementIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.settings != oldWidget.settings ||
        widget.client != oldWidget.client) {
      _cache.dispose();
      _cache = CoverCache(widget.settings, client: widget.client);
      _load();
    } else if (widget.url != oldWidget.url) {
      _load();
    }
  }

  @override
  void dispose() {
    _cache.dispose();
    super.dispose();
  }

  Widget _placeholder({bool error = false}) => flapp.AppImagePlaceholder(
    glyph: widget.achieved ? flapp.AppGlyphs.star : flapp.AppGlyphs.lock,
    width: 48,
    height: 48,
    error: error,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<CachedCover?>(
    future: _image,
    builder: (context, snapshot) {
      final cached = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      if (cached == null) return _placeholder(error: snapshot.hasError);
      return flapp.AppImage(
        url: cached.url,
        file: cached.file,
        width: 48,
        height: 48,
        borderRadius: BorderRadius.circular(6),
        placeholderGlyph: widget.achieved
            ? flapp.AppGlyphs.star
            : flapp.AppGlyphs.lock,
        errorBuilder: (_, _, _) => _placeholder(error: true),
      );
    },
  );
}
