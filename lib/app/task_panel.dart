import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/task_center.dart';
import '../features/patching/goldberg_generation_session.dart';
import '../features/patching/goldberg_generation_sheet.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

class TaskPanel extends StatelessWidget {
  const TaskPanel({
    super.key,
    required this.tasks,
    this.onTaskPressed,
    this.onCancelTask,
  });

  final TaskCenter tasks;
  final void Function(TaskProgress task)? onTaskPressed;
  final void Function(TaskProgress task)? onCancelTask;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tasks,
    builder: (context, _) => flapp.SideSheetScaffold(
      title: context.l10n.tasks,
      actions: [
        flapp.SideSheetHeaderButton(
          tooltip: context.l10n.clearCompleted,
          onPressed:
              tasks.tasks.any((task) => task.status != TaskStatus.running)
              ? tasks.clearCompleted
              : null,
          icon: const ui.GlyphIcon(flapp.AppGlyphs.clearAll, size: 24),
        ),
      ],
      body: Padding(
        padding: tasks.tasks.isEmpty
            ? EdgeInsets.only(
                top: flapp.SideSheetScaffold.headerHeight + 16,
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
              )
            : EdgeInsets.zero,
        child: ui.NullStatusSwitcher(
          isEmpty: tasks.tasks.isEmpty,
          nullStatus: ui.NullStatus(
            label: context.l10n.allClear,
            description: context.l10n.downloadsImportsAndBackupsWillAppearHere,
            illustration: flapp.AppIllustration.data,
          ),
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(
              16,
              flapp.SideSheetScaffold.headerHeight + 16,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: tasks.tasks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final task = tasks.tasks[index];
              final hasOutput =
                  task.status == TaskStatus.succeeded &&
                  task.outputPath != null;
              final generation = task.details;
              final open = generation is GoldbergGenerationSession
                  ? () => _openGeneration(context, generation)
                  : onTaskPressed != null &&
                        (task.actionId != null || hasOutput)
                  ? () {
                      Navigator.of(context).pop();
                      onTaskPressed!(task);
                    }
                  : null;
              return _TaskCard(
                task: task,
                tasks: tasks,
                onPressed: open,
                onRetry: task.canRetry ? () => _retry(context, task) : null,
                onCancel: onCancelTask == null
                    ? null
                    : () {
                        tasks.cancel(task.id);
                        onCancelTask!(task);
                      },
              );
            },
          ),
        ),
      ),
    ),
  );

  Future<void> _retry(BuildContext context, TaskProgress task) async {
    try {
      await tasks.retry(task.id);
    } catch (error) {
      if (context.mounted) appui.showAppError(context, error);
    }
  }

  Future<void> _openGeneration(
    BuildContext context,
    GoldbergGenerationSession session,
  ) async {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context)!;
    navigator.pop();
    await route.completed;
    if (!navigator.mounted) return;
    await ui.showModalSideSheet<void>(
      context: navigator.context,
      builder: (_) => GoldbergGenerationSheet(
        result: session.result,
        tasks: session.tasks,
        task: session.task,
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.task,
    required this.tasks,
    this.onPressed,
    this.onCancel,
    this.onRetry,
  });

  final TaskProgress task;
  final TaskCenter tasks;
  final VoidCallback? onPressed;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final running = task.status == TaskStatus.running;
    final progress = task.progress?.clamp(0.0, 1.0);
    final percent = progress == null ? null : (progress * 100).round();
    final showProgress = running || task.outputPath != null;
    final resultSummary = task.status == TaskStatus.succeeded
        ? task.resultSummary
        : null;
    final detail =
        resultSummary ??
        (task.status == TaskStatus.succeeded && task.outputPath != null
            ? task.outputPath!
            : (task.error == null
                      ? null
                      : appui.appErrorText(context, task.error!)) ??
                  (task.cancellationRequested && running
                      ? context.l10n.cancelling
                      : task.message));
    final color = switch (task.status) {
      TaskStatus.failed => context.colorScheme.error,
      TaskStatus.succeeded => context.colorScheme.primary,
      _ => context.colorScheme.onSurfaceVariant,
    };
    return ui.Card(
      radius: 20,
      inert: onPressed == null,
      onPressed: onPressed,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ui.GlyphIcon(
                  switch (task.status) {
                    TaskStatus.succeeded => flapp.AppGlyphs.checkCircle,
                    TaskStatus.failed => flapp.AppGlyphs.error,
                    TaskStatus.cancelled => flapp.AppGlyphs.block,
                    _ => flapp.AppGlyphs.cloudDownload,
                  },
                  size: 20,
                  color: color,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui.AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
                if (onRetry != null)
                  ui.TonalButton(
                    key: ValueKey('task-retry-${task.id}'),
                    size: ui.TonalButtonSize.compact,
                    label: context.l10n.retry,
                    onPressed: onRetry,
                  ),
                if (running)
                  IconButton(
                    onPressed: task.cancellationRequested
                        ? null
                        : onCancel ?? () => tasks.cancel(task.id),
                    tooltip: context.l10n.cancel,
                    icon: const ui.GlyphIcon(flapp.AppGlyphs.close, size: 18),
                  ),
                if (!running && onPressed != null)
                  Tooltip(
                    message: task.details is GoldbergGenerationSession
                        ? context.l10n.details
                        : context.l10n.downloadFolder,
                    child: ui.GlyphIcon(
                      task.details is GoldbergGenerationSession
                          ? flapp.AppGlyphs.chevronForward
                          : flapp.AppGlyphs.openExternal,
                      size: 18,
                    ),
                  ),
              ],
            ),
            if (showProgress) ...[
              const SizedBox(height: 10),
              Semantics(
                value: percent == null ? null : '$percent%',
                child: ui.LinearProgressIndicator(
                  key: ValueKey('task-progress-${task.id}'),
                  value: task.progress,
                  minHeight: 6,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    detail,
                    maxLines: resultSummary == null ? 2 : null,
                    overflow: resultSummary == null
                        ? TextOverflow.ellipsis
                        : null,
                    style: ui.AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: task.status == TaskStatus.failed
                              ? color
                              : context.colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
                if (showProgress && percent != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '$percent%',
                    style: ui.AppTextStyle.caption1
                        .of(context, emphasized: true)
                        .copyWith(color: context.colorScheme.primary),
                  ),
                ],
              ],
            ),
            if (task.logs.isNotEmpty || task.error != null)
              flapp.CollapsibleSection(
                label: context.l10n.showLogs,
                itemCount: 1,
                showCount: false,
                initiallyExpanded: false,
                headerStyle: ui.AppTextStyle.caption1.of(
                  context,
                  emphasized: true,
                ),
                itemBuilder: (context, _) => SizedBox(
                  width: double.infinity,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: context.raisedSurfaceLevel.colorOf(
                          context.colorScheme,
                        ),
                        shape: ui.AppShape.md,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: SelectionArea(
                          child: Text(
                            [
                              ...task.logs,
                              if (task.error != null) '${task.error}',
                            ].join('\n'),
                            style: ui.AppTextStyle.caption1
                                .of(context)
                                .copyWith(
                                  fontFamily: 'Consolas',
                                  height: 1.5,
                                  color: context.colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
