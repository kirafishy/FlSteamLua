import 'package:flapp_ui/icons.dart';
import 'package:flapp_ui/markdown.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/localization.dart';
import '../feedback.dart';

/// Shared Markdown presentation for bundled and upstream release notes.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes({super.key, required this.data, this.baseUrl});

  final String data;
  final Uri? baseUrl;

  Uri? _webUri(String href) {
    final parsed = Uri.tryParse(href);
    if (parsed == null) return null;
    final uri = baseUrl?.resolveUri(parsed) ?? parsed;
    return (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty
        ? uri
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final openFailure = context.l10n.operationFailedDetails;
    return FlappMarkdown(
      data: data,
      onTapLink: (href) async {
        final uri = _webUri(href);
        if (uri == null) return;
        try {
          if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            throw StateError(openFailure);
          }
        } catch (error) {
          if (context.mounted) showAppError(context, error);
        }
      },
      imageBuilder: (_, uri, title, alt) {
        final image = _webUri(uri.toString());
        if (image == null) return Text(alt ?? title ?? '');
        return Image.network(
          image.toString(),
          semanticLabel: alt,
          errorBuilder: (_, _, _) => const GlyphIcon(AppGlyphs.wifiOff),
        );
      },
    );
  }
}
