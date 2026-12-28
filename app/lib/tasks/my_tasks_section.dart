import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/warm_widgets.dart';
import '../voice/voice_task_page.dart' show taskPriorityLabel;
import 'task_models.dart';
import 'task_repository.dart';

/// "My tasks" on the home screen: open tasks first, then recent done ones.
class MyTasksSection extends StatefulWidget {
  const MyTasksSection({super.key, required this.store, required this.refresh});

  final TaskStore store;

  /// Bumped by the dashboard after new tasks were saved.
  final Listenable refresh;

  @override
  State<MyTasksSection> createState() => _MyTasksSectionState();
}

class _MyTasksSectionState extends State<MyTasksSection> {
  List<UserTask>? _tasks;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    widget.refresh.addListener(_reload);
    unawaited(_reload());
  }

  @override
  void didUpdateWidget(MyTasksSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) {
      oldWidget.refresh.removeListener(_reload);
      widget.refresh.addListener(_reload);
    }
  }

  @override
  void dispose() {
    widget.refresh.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final request = ++_request;
    try {
      final tasks = await widget.store.load();
      if (mounted && request == _request) {
        setState(() {
          _tasks = tasks;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    }
  }

  Future<void> _change(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(context.l10n.tasksSaveFailed)));
      }
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final tasks = _tasks;
    final open = tasks?.where((task) => !task.done).toList() ?? const [];
    final done = tasks?.where((task) => task.done).toList() ?? const [];
    final theme = Theme.of(context);
    final palette = DeadlineStatusPalette.of(context);
    return Card(
      key: const ValueKey('my-tasks'),
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  WarmIconBadge(
                    icon: Icons.task_alt_outlined,
                    size: 36,
                    iconSize: 18,
                    foreground: theme.colorScheme.primary,
                    background: theme.colorScheme.primaryContainer,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        labels.tasksTitle,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  if (open.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: palette.insetSurface,
                        borderRadius: BorderRadius.circular(
                          SmartDeadlineTheme.pillRadius,
                        ),
                        border: Border.all(color: palette.cardBorder),
                      ),
                      child: Text(
                        MaterialLocalizations.of(context)
                            .formatDecimal(open.length),
                        style: tabularStyle(theme.textTheme.labelMedium),
                      ),
                    ),
                ],
              ),
            ),
            if (tasks == null && !_failed)
              const Padding(
                padding: EdgeInsets.all(16),
                child: LinearProgressIndicator(),
              )
            else if (_failed && tasks == null)
              ListTile(
                title: Text(labels.tasksLoadFailed),
                trailing: TextButton(
                  onPressed: _reload,
                  child: Text(labels.retry),
                ),
              )
            else if (open.isEmpty && done.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  labels.tasksEmpty,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final task in open) _tile(context, task),
            if (done.isNotEmpty)
              ExpansionTile(
                title: Text(labels.tasksDoneCount(done.length.toString())),
                children: [for (final task in done) _tile(context, task)],
              ),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, UserTask task) {
    final labels = context.l10n;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final due = task.dueAt;
    final overdue = !task.done && due != null && due.isBefore(DateTime.now());
    final details = [
      due == null
          ? labels.tasksNoDate
          : DateFormat.yMMMEd(locale).add_Hm().format(due),
      if (task.priority != TaskPriority.normal)
        taskPriorityLabel(context, task.priority),
      if (task.notes case final notes? when notes.isNotEmpty) notes,
    ];
    return ListTile(
      key: ValueKey('task:${task.id}'),
      leading: Checkbox(
        value: task.done,
        semanticLabel: labels.tasksMarkDone(task.title),
        onChanged: (value) =>
            _change(() => widget.store.setDone(task.id, value ?? false)),
      ),
      title: Text(
        task.title,
        style: task.done
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: Text(
        details.join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: overdue ? TextStyle(color: theme.colorScheme.error) : null,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (task.priority == TaskPriority.high && !task.done)
            Icon(Icons.priority_high, color: theme.colorScheme.error),
          IconButton(
            tooltip: labels.tasksDelete,
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _change(() => widget.store.delete(task.id)),
          ),
        ],
      ),
    );
  }
}
