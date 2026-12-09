// FlClash-styled application license browser.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flapp_ui/collapsible_section.dart';
import 'package:flapp_ui/scaffold.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../l10n/localization.dart';

class AppLicensePage extends StatefulWidget {
  const AppLicensePage({super.key});

  @override
  State<AppLicensePage> createState() => _AppLicensePageState();
}

class _AppLicensePageState extends State<AppLicensePage> {
  late final Future<List<LicenseEntry>> _licenses = LicenseRegistry.licenses
      .toList();

  @override
  Widget build(BuildContext context) => AppScaffold(
    title: context.l10n.openSourceLicenses,
    body: FutureBuilder<List<LicenseEntry>>(
      future: _licenses,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: ActivityIndicator.page());
        }
        final entries = snapshot.data!;
        return ListView.separated(
          padding: Scrollbar.pageContentPadding(
            context,
            horizontal: context.listInsets.margin,
            top: context.contentTopPadding,
            bottom: 24 + context.bottomInset,
          ),
          itemCount: entries.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            final entry = entries[index];
            final text = entry.paragraphs
                .map((paragraph) => paragraph.text)
                .join('\n\n');
            return CollapsibleSection(
              label: entry.packages.join(', '),
              initiallyExpanded: false,
              showCount: false,
              itemCount: 1,
              itemBuilder: (context, _) => Card(
                inert: true,
                child: SelectableText(
                  text,
                  style: AppTextStyle.footnote.of(context),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
