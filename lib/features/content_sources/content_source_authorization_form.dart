import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'content_source_authorization.dart';

class ContentSourceAuthorizationForm extends StatefulWidget {
  const ContentSourceAuthorizationForm({
    super.key,
    required this.name,
    required this.authorization,
  });

  final String name;
  final ContentSourceAuthorization authorization;

  @override
  State<ContentSourceAuthorizationForm> createState() =>
      _ContentSourceAuthorizationFormState();
}

class _ContentSourceAuthorizationFormState
    extends State<ContentSourceAuthorizationForm> {
  final _code = TextEditingController();
  ContentSourceVerification? _verification;
  bool _loading = true;
  bool _authorizing = false;

  @override
  void initState() {
    super.initState();
    widget.authorization.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    widget.authorization.removeListener(_changed);
    _code.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final verification = await widget.authorization.fetchVerification();
      if (mounted) setState(() => _verification = verification);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _authorize() async {
    if (_code.text.trim().isEmpty) {
      ui.showAppFeedback(context, context.l10n.sourceEnterVerificationCode);
      return;
    }
    setState(() => _authorizing = true);
    try {
      await widget.authorization.authorize(_code.text);
      if (!mounted) return;
      _code.clear();
      ui.showAppSuccess(context, context.l10n.sourceAuthorizationSucceeded);
      Navigator.pop(context);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _authorizing = false);
    }
  }

  Future<void> _open(Uri uri) async {
    final failure = context.l10n.operationFailed;
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError(failure);
      }
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.authorization.signOut();
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final authorized = widget.authorization.authorized;
    final expiresAt = widget.authorization.expiresAt;
    final verification = _verification;
    final busy = _authorizing || _loading;
    return ui.FormPage(
      title: widget.name,
      saveLabel: texts.authorize,
      onSave: _authorize,
      saving: _authorizing,
      canSave: !busy && verification != null && _code.text.trim().isNotEmpty,
      actions: [
        ui.FormPageAction(
          glyph: ui.AppGlyphs.refresh,
          tooltip: texts.sourceRefreshVerification,
          onPressed: busy ? null : _load,
        ),
      ],
      children: [
        ui.generateSection(
          items: [
            ui.DecorationListItem(
              key: const ValueKey('source-auth-state'),
              leading: ui.GlyphIcon(
                authorized ? ui.AppGlyphs.checkCircle : ui.AppGlyphs.key,
              ),
              title: Text(
                authorized
                    ? texts.sourceAuthorized
                    : texts.sourceAuthorizationRequired,
              ),
              subtitle: expiresAt == null
                  ? null
                  : Text(
                      texts.sourceAuthorizationExpiresAt(
                        DateFormat(
                          'yyyy-MM-dd HH:mm',
                        ).format(expiresAt.toLocal()),
                      ),
                    ),
              trailing: authorized
                  ? ui.TonalButton(
                      onPressed: busy ? null : _signOut,
                      label: texts.signOut,
                    )
                  : null,
            ),
          ],
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: ui.CommonCircleLoading()),
          )
        else if (verification != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: ui.QrCodeView(
                key: const ValueKey('source-verification-qr'),
                data: verification.link.toString(),
                size: 208,
              ),
            ),
          ),
          ui.ListFooter(
            text: verification.description.isEmpty
                ? texts.sourceVerificationHint
                : verification.description,
          ),
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.openExternal),
                title: Text(texts.sourceOpenVerification),
                onPressed: busy ? null : () => _open(verification.link),
              ),
            ],
          ),
          ui.generateSection(
            items: [
              ui.FormRow(
                title: texts.sourceVerificationCode,
                trailing: ui.FormRowTextField(
                  key: const ValueKey('source-verification-code'),
                  controller: _code,
                  hintText: texts.sourceVerificationCodeHint,
                  enabled: !busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => setState(() {}),
                  onFieldSubmitted: (_) {
                    if (!busy) _authorize();
                  },
                ),
              ),
            ],
          ),
        ] else
          ui.NullStatus(
            label: texts.sourceVerificationUnavailable,
            scrollable: false,
            action: ui.TonalButton(onPressed: _load, label: texts.retry),
          ),
      ],
    );
  }
}
