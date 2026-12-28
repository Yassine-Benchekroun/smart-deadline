import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../catalog/catalog_icons.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_settings.dart';
import '../theme/warm_widgets.dart';
import 'deadline_labels.dart';
import 'deadline_metadata_editor.dart';
import 'deadline_models.dart';
import 'deadline_repository.dart';

class DeadlineDetailScreen extends StatefulWidget {
  const DeadlineDetailScreen({
    super.key,
    required this.repository,
    required this.deadline,
    required this.today,
    this.ownerId,
    this.groupName,
    this.startEditing = false,
    this.canEdit = true,
    this.canEditDetails = false,
    this.onClose,
    this.onChanged,
  });

  final DeadlineRepository repository;
  final DashboardDeadline deadline;
  final DateTime today;
  final String? ownerId;
  final String? groupName;
  final bool startEditing;
  final bool canEdit;
  final bool canEditDetails;
  final VoidCallback? onClose;
  final VoidCallback? onChanged;

  @override
  State<DeadlineDetailScreen> createState() => _DeadlineDetailScreenState();
}

class _DeadlineDetailScreenState extends State<DeadlineDetailScreen> {
  late DashboardDeadline? _record = widget.deadline;
  late DateTime _today = widget.today;
  late bool _editing = widget.startEditing && widget.canEdit;
  DateTime? _endDate;
  DeadlineDetailLabel? _notice;
  bool _busy = false;
  bool _needsReload = false;

  void _edit(bool enabled) {
    setState(() {
      _editing = enabled;
      _endDate = null;
      _notice = null;
    });
  }

  DateTime _pickerDate(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  Future<void> _chooseEnd() async {
    final first = _pickerDate(_today);
    final last = DateTime(9999, 12, 31);
    final previous = _endDate ?? _record?.endDate ?? _today;
    final initial = _pickerDate(previous);
    final selected = await showDatePicker(
      context: context,
      useRootNavigator: false,
      firstDate: first,
      lastDate: last,
      initialDate: initial.isBefore(first) ? first : initial,
      currentDate: first,
      helpText: DeadlineDetailLabel.chooseEndDate.of(context),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _endDate = selected;
      _notice = null;
    });
  }

  Future<void> _save() async {
    final previous = _record;
    final desired = _endDate;
    if (!widget.canEdit ||
        previous == null ||
        desired == null ||
        _busy ||
        _needsReload) {
      return;
    }
    final notifyDashboard = widget.onChanged;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final accepted = await widget.repository.setEndDate(previous, desired);
      if (!mounted) return;
      final current = previous.withSavedDates(accepted);
      setState(() {
        _record = current;
        final start = current.startDate;
        if (start != null && _pickerDate(start).isAfter(_pickerDate(_today))) {
          _today = start;
        }
        _editing = false;
        _endDate = null;
        _notice = current.dateRevision == previous.dateRevision
            ? DeadlineDetailLabel.dateUnchanged
            : DeadlineDetailLabel.saved;
      });
    } catch (error) {
      _writeFailure(error, DeadlineDetailLabel.dateRejected);
    } finally {
      if (mounted) setState(() => _busy = false);
      notifyDashboard?.call();
    }
  }

  Future<void> _saveMetadata() async {
    final previous = _record;
    if (!widget.canEditDetails || previous == null || _busy || _needsReload) {
      return;
    }
    final changes = await editDeadlineMetadata(context, previous);
    if (!mounted || changes == null || !widget.canEditDetails) return;
    final notifyDashboard = widget.onChanged;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await widget.repository.updateDetails(
        previous,
        notes: changes.notes,
        amountMad: changes.amountMad,
      );
      if (!mounted) return;
      try {
        await _refreshCurrent(success: DeadlineDetailLabel.metadataSaved);
      } catch (error) {
        if (!mounted) return;
        setState(() {
          if (_accessLost(error)) _record = null;
          _needsReload = true;
          _notice = DeadlineDetailLabel.metadataReload;
        });
      }
    } catch (error) {
      _writeFailure(error, DeadlineDetailLabel.detailsRejected);
    } finally {
      if (mounted) setState(() => _busy = false);
      notifyDashboard?.call();
    }
  }

  String? _errorCode(Object error) =>
      error is PostgrestException ? error.code : null;

  bool _accessLost(Object error) => switch (_errorCode(error)) {
    '42501' || 'P0002' || 'PGRST301' || 'PGRST303' => true,
    _ => false,
  };

  void _writeFailure(Object error, DeadlineDetailLabel invalidInput) {
    if (!mounted) return;
    final accessLost = _accessLost(error);
    setState(() {
      if (accessLost) _record = null;
      _notice = accessLost
          ? DeadlineDetailLabel.deadlineUnavailable
          : switch (_errorCode(error)) {
              '40001' => DeadlineDetailLabel.dateConflict,
              '22023' => invalidInput,
              _ => DeadlineDetailLabel.writeUnconfirmed,
            };
      _needsReload = true;
    });
  }

  Future<void> _refreshCurrent({DeadlineDetailLabel? success}) async {
    final snapshot = await widget.repository.loadDashboard(
      ownerId: widget.ownerId,
    );
    if (!mounted) return;
    final current = snapshot.groups
        .expand((group) => group.deadlines)
        .where((deadline) => deadline.id == widget.deadline.id)
        .firstOrNull;
    setState(() {
      _record = current;
      _today = snapshot.today;
      _endDate = null;
      _needsReload = false;
      _notice = current == null
          ? DeadlineDetailLabel.deadlineUnavailable
          : success;
    });
  }

  Future<void> _reload() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _refreshCurrent();
      if (mounted) widget.onChanged?.call();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (_accessLost(error)) _record = null;
        _notice = DeadlineDetailLabel.reloadFailed;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    final action = record?.endDate == null
        ? DeadlineDetailLabel.setDeadline
        : DeadlineDetailLabel.renew;
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: scaffoldCanvasColor(context),
        appBar: AppBar(
          automaticallyImplyLeading: !_busy,
          leading: !_busy && widget.onClose != null
              ? BackButton(onPressed: widget.onClose)
              : null,
          title: Text(
            (_editing && record != null ? action : DeadlineDetailLabel.details)
                .of(context),
          ),
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: LinearProgressIndicator(),
                    ),
                  if (record != null) ...[
                    Builder(
                      builder: (context) {
                        final status = record.statusOn(_today);
                        final tone = DeadlineStatusPalette.of(context)
                            .forStatus(status);
                        final days = record.remainingDays(_today);
                        final dayText = days == null
                            ? null
                            : days < 0
                            ? context.l10n.dashboardOverdue(-days)
                            : context.l10n.dashboardRemaining(days);
                        return Card(
                          margin: const EdgeInsets.only(bottom: 14),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    WarmIconBadge(
                                      icon: catalogIcon(record.icon),
                                      size: 46,
                                      iconSize: 22,
                                      foreground: tone.foreground,
                                      background: tone.background,
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            record.nameFor(
                                                  Localizations.localeOf(
                                                    context,
                                                  ).languageCode,
                                                ) ??
                                                context
                                                    .l10n
                                                    .catalogNameUnavailable,
                                            style: theme.textTheme.titleLarge,
                                          ),
                                          if (widget.groupName case final g?)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 2,
                                              ),
                                              child: Text(
                                                g,
                                                style: theme
                                                    .textTheme
                                                    .bodyMedium
                                                    ?.copyWith(
                                                      color: theme
                                                          .colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                WarmStatusPill(
                                  tone: tone,
                                  icon: deadlineStatusIconData(status),
                                  label: deadlineStatusLabel(
                                    context.l10n,
                                    status,
                                  ),
                                  trailing: dayText,
                                ),
                                if (_editing && record.endDate != null) ...[
                                  const SizedBox(height: 16),
                                  Text(
                                    DeadlineDetailLabel.previousDates.of(
                                      context,
                                    ),
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ],
                                if (!_editing || record.endDate != null) ...[
                                  const SizedBox(height: 12),
                                  WarmInsetPanel(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        _DateValue(
                                          label: DeadlineDetailLabel.startDate,
                                          value: record.startDate,
                                        ),
                                        const Divider(height: 20),
                                        _DateValue(
                                          label: DeadlineDetailLabel.endDate,
                                          value: record.endDate,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    if (_editing)
                      Card(
                        margin: const EdgeInsets.only(bottom: 14),
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                DeadlineDetailLabel.newDates.of(context),
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 12),
                              WarmInsetPanel(
                                child: _DateValue(
                                  label: DeadlineDetailLabel.newStartPreview,
                                  value: _today,
                                ),
                              ),
                              const SizedBox(height: 14),
                              OutlinedButton.icon(
                                onPressed: _busy || _needsReload
                                    ? null
                                    : _chooseEnd,
                                icon: const Icon(Icons.date_range_outlined),
                                label: Text(
                                  _endDate == null
                                      ? DeadlineDetailLabel.chooseEndDate.of(
                                          context,
                                        )
                                      : '${DeadlineDetailLabel.newEndDate.of(context)} · ${formatDeadlineDate(context, _endDate!)}',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  if (_notice case final notice?)
                    Card(
                      margin: const EdgeInsets.only(bottom: 14),
                      color: theme.colorScheme.secondaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            notice.of(context),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_needsReload)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _reload,
                        icon: const Icon(Icons.refresh),
                        label: Text(DeadlineDetailLabel.reload.of(context)),
                      ),
                    ),
                  if (record != null && widget.canEdit && !_needsReload)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _editing
                          ? Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                FilledButton(
                                  onPressed: _busy || _endDate == null
                                      ? null
                                      : _save,
                                  child: Text(
                                    DeadlineDetailLabel.save.of(context),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _busy ? null : () => _edit(false),
                                  child: Text(context.l10n.cancel),
                                ),
                              ],
                            )
                          : Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                FilledButton(
                                  onPressed: _busy ? null : () => _edit(true),
                                  child: Text(action.of(context)),
                                ),
                                if (widget.canEditDetails)
                                  OutlinedButton.icon(
                                    onPressed: _busy ? null : _saveMetadata,
                                    icon: const Icon(Icons.edit_outlined),
                                    label: Text(
                                      DeadlineDetailLabel.editDetails.of(
                                        context,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                    )
                  else if (record != null &&
                      widget.canEditDetails &&
                      !_editing &&
                      !_needsReload)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _saveMetadata,
                          icon: const Icon(Icons.edit_outlined),
                          label: Text(
                            DeadlineDetailLabel.editDetails.of(context),
                          ),
                        ),
                      ),
                    ),
                  if (record?.amountMad != null ||
                      (record?.notes?.isNotEmpty ?? false))
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (record?.amountMad case final amount?) ...[
                              Text(
                                DeadlineDetailLabel.amount.of(context),
                                style: theme.textTheme.labelMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                formatDeadlineAmount(context, amount),
                                style: tabularStyle(
                                  theme.textTheme.titleMedium,
                                ),
                              ),
                              if (record?.notes?.isNotEmpty ?? false)
                                const Divider(height: 24),
                            ],
                            if (record?.notes case final notes?
                                when notes.isNotEmpty) ...[
                              Text(
                                DeadlineDetailLabel.notes.of(context),
                                style: theme.textTheme.labelMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(notes, style: theme.textTheme.bodyLarge),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DateValue extends StatelessWidget {
  const _DateValue({required this.label, required this.value});

  final DeadlineDetailLabel label;
  final DateTime? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label.of(context), style: theme.textTheme.labelMedium),
        const SizedBox(height: 4),
        value == null
            ? Text(
                DeadlineDetailLabel.noDate.of(context),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            : Text(
                formatDeadlineDate(context, value!),
                textDirection: TextDirection.ltr,
                style: tabularStyle(theme.textTheme.titleMedium)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
      ],
    );
  }
}
