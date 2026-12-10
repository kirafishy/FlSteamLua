import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';

import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'goldberg_game_info_service.dart';
import 'goldberg_generation_session.dart';

export 'goldberg_generation_session.dart' show GoldbergGenerationReport;

class GoldbergGenerationSheet extends StatelessWidget {
  const GoldbergGenerationSheet({
    super.key,
    required this.result,
    required this.tasks,
    required this.task,
  });

  final Future<GoldbergGenerationReport> result;
  final TaskCenter tasks;
  final TaskProgress task;

  @override
  Widget build(BuildContext context) => flapp.SideSheetScaffold(
    key: const ValueKey('goldberg-generation-sheet'),
    title: context.l10n.goldbergGenerateInfo,
    actions: [
      ui.Tooltip(
        key: const ValueKey('goldberg-generation-info'),
        message: context.l10n.goldbergGenerateHint,
        triggerMode: TooltipTriggerMode.tap,
        preferBelow: false,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: ui.GlyphIcon(flapp.AppGlyphs.info, size: 18),
        ),
      ),
    ],
    body: FutureBuilder<GoldbergGenerationReport>(
      future: result,
      builder: (context, snapshot) {
        final texts = context.l10n;
        final report = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done) {
          return ListenableBuilder(
            listenable: tasks,
            builder: (context, _) {
              final progress = task.progress?.clamp(0.0, 1.0);
              final percent = progress == null
                  ? null
                  : (progress * 100).round();
              final message = task.cancellationRequested
                  ? texts.cancelling
                  : task.message.isEmpty
                  ? texts.goldbergGenerateInfo
                  : task.message;
              return ui.Scrollbar(
                controller: null,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    16,
                    flapp.SideSheetScaffold.headerHeight + 16,
                    16,
                    24,
                  ),
                  children: [
                    ui.Card(
                      key: const ValueKey('goldberg-generation-progress-panel'),
                      shape: ui.AppShape.xl,
                      inert: true,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const ui.ActivityIndicator(
                                key: ValueKey('goldberg-generation-loading'),
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  message,
                                  key: const ValueKey(
                                    'goldberg-generation-phase',
                                  ),
                                  style: ui.AppTextStyle.subheadline.of(
                                    context,
                                  ),
                                ),
                              ),
                              if (percent != null) ...[
                                const SizedBox(width: 12),
                                Text(
                                  '$percent%',
                                  key: const ValueKey(
                                    'goldberg-generation-percent',
                                  ),
                                  style: ui.AppTextStyle.caption1.of(context),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 16),
                          Semantics(
                            label: message,
                            value: percent == null ? null : '$percent%',
                            child: ui.LinearProgressIndicator(
                              key: const ValueKey(
                                'goldberg-generation-progress',
                              ),
                              value: task.progress,
                              minHeight: 6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: ui.TonalButton(
                        key: const ValueKey('goldberg-generation-cancel'),
                        label: texts.cancel,
                        onPressed: task.cancellationRequested
                            ? null
                            : () => tasks.cancel(task.id),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        }
        if (snapshot.hasError) {
          return ui.NullStatus(
            label: snapshot.error is TaskCancelled
                ? texts.operationCancelled
                : texts.operationFailed,
            illustration: snapshot.error is TaskCancelled
                ? flapp.AppIllustration.data
                : flapp.AppIllustration.error,
          );
        }
        return ui.Scrollbar(
          controller: null,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              16,
              flapp.SideSheetScaffold.headerHeight + 16,
              16,
              24,
            ),
            children: [
              ui.generateSection(
                title: report!.result.incomplete
                    ? texts.goldbergGeneratePartial
                    : texts.goldbergGenerateComplete,
                items: [
                  for (final part in report.result.parts)
                    ui.DecorationListItem(
                      key: ValueKey('goldberg-generation-${part.kind.name}'),
                      title: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(goldbergInfoLabel(texts, part.kind)),
                          ),
                          if (part.issue != GoldbergInfoIssue.none)
                            ui.Tooltip(
                              key: ValueKey(
                                'goldberg-generation-${part.kind.name}-info',
                              ),
                              message: switch (part.issue) {
                                GoldbergInfoIssue.cached =>
                                  texts.goldbergGenerateCached,
                                GoldbergInfoIssue.invalidData =>
                                  texts.goldbergGenerateInvalidData,
                                GoldbergInfoIssue.sourceUnavailable =>
                                  texts.goldbergGenerateUnavailable,
                                GoldbergInfoIssue.none => '',
                              },
                              triggerMode: TooltipTriggerMode.tap,
                              preferBelow: false,
                              child: const Padding(
                                padding: EdgeInsets.all(10),
                                child: ui.GlyphIcon(
                                  flapp.AppGlyphs.info,
                                  size: 18,
                                ),
                              ),
                            ),
                        ],
                      ),
                      trailing: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (part.count > 0)
                            Text(
                              texts.goldbergGenerateCount(part.count),
                              style: ui.AppTextStyle.caption1.of(context),
                            ),
                          ui.MetaChip(
                            label: switch (part.status) {
                              GoldbergInfoStatus.complete =>
                                texts.goldbergGenerateStatusComplete,
                              GoldbergInfoStatus.partial =>
                                texts.goldbergGenerateStatusPartial,
                              GoldbergInfoStatus.unavailable =>
                                texts.goldbergGenerateStatusUnavailable,
                              GoldbergInfoStatus.empty =>
                                texts.goldbergGenerateStatusEmpty,
                            },
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  texts.goldbergGenerateStaged(report.stagedCount),
                  style: ui.AppTextStyle.caption1.of(context),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

String goldbergInfoLabel(AppLocalizations texts, GoldbergInfoKind kind) =>
    switch (kind) {
      GoldbergInfoKind.application => texts.goldbergGenerateApplication,
      GoldbergInfoKind.localConfiguration =>
        texts.goldbergGenerateLocalConfiguration,
      GoldbergInfoKind.interfaces => texts.goldbergGenerateInterfaces,
      GoldbergInfoKind.dlc => texts.goldbergGenerateDlc,
      GoldbergInfoKind.achievements => texts.achievements,
      GoldbergInfoKind.statistics => texts.goldbergCategoryStats,
      GoldbergInfoKind.inventory => texts.goldbergGenerateInventory,
      GoldbergInfoKind.controllers => texts.goldbergGenerateControllers,
      GoldbergInfoKind.images => texts.goldbergGenerateImages,
    };
