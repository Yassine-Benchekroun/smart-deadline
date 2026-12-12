import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../l10n/l10n.dart';
import 'calendar_dates.dart';
import 'deadline_labels.dart';
import 'deadline_models.dart';

enum CalendarStatus { all, attention, valid, upcoming, urgent, expired }

class DeadlineCalendarView {
  DateTime? date;
  CalendarPeriod period = CalendarPeriod.month;
  String category = '';
  String type = '';
  CalendarStatus status = CalendarStatus.all;
}

typedef _Event = ({
  DashboardGroup group,
  DashboardDeadline deadline,
  DeadlineStatus status,
});

class DeadlineCalendar extends StatefulWidget {
  const DeadlineCalendar({
    super.key,
    required this.snapshot,
    required this.loading,
    required this.view,
    this.banner,
    required this.onReload,
    required this.onOpen,
    this.onClose,
  });

  final DashboardSnapshot? snapshot;
  final bool loading;
  final DeadlineCalendarView view;
  final Widget? banner;
  final Future<void> Function() onReload;
  final void Function(DashboardGroup, DashboardDeadline) onOpen;
  final VoidCallback? onClose;

  @override
  State<DeadlineCalendar> createState() => _DeadlineCalendarState();
}

class _DeadlineCalendarState extends State<DeadlineCalendar> {
  DeadlineCalendarView get _view => widget.view;
  String get _language => Localizations.localeOf(context).languageCode;
  MaterialLocalizations get _material => MaterialLocalizations.of(context);

  String _periodLabel(CalendarPeriod period) => switch (period) {
    CalendarPeriod.day => context.l10n.calendarDay,
    CalendarPeriod.week => context.l10n.calendarWeek,
    CalendarPeriod.month => context.l10n.calendarMonth,
    CalendarPeriod.year => context.l10n.calendarYear,
  };

  String _filterLabel(CalendarStatus status) => switch (status) {
    CalendarStatus.all => context.l10n.calendarAll,
    CalendarStatus.attention => context.l10n.calendarAttention,
    CalendarStatus.valid => context.l10n.dashboardValid,
    CalendarStatus.upcoming => context.l10n.dashboardUpcoming,
    CalendarStatus.urgent => context.l10n.dashboardUrgent,
    CalendarStatus.expired => context.l10n.dashboardExpired,
  };

  bool _matches(DeadlineStatus status) => switch (_view.status) {
    CalendarStatus.all => true,
    CalendarStatus.attention =>
      status == DeadlineStatus.urgent || status == DeadlineStatus.expired,
    CalendarStatus.valid => status == DeadlineStatus.valid,
    CalendarStatus.upcoming => status == DeadlineStatus.upcoming,
    CalendarStatus.urgent => status == DeadlineStatus.urgent,
    CalendarStatus.expired => status == DeadlineStatus.expired,
  };

  String _title(_Event event) =>
      event.deadline.nameFor(_language) ?? context.l10n.catalogNameUnavailable;

  String _groupName(DashboardGroup group) =>
      group.nameFor(_language) ?? context.l10n.catalogNameUnavailable;

  void _select(DateTime date, CalendarPeriod period) => setState(() {
    _view.date = date;
    _view.period = period;
  });

  Future<void> _jump(DateTime date) async {
    final selected = await showDialog<DateTime>(
      context: context,
      useRootNavigator: false,
      builder: (context) => _CalendarJump(initial: date),
    );
    if (!mounted || selected == null) return;
    _select(
      selected,
      _view.period == CalendarPeriod.year ? CalendarPeriod.month : _view.period,
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final snapshot = widget.snapshot;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: widget.onClose == null
            ? null
            : BackButton(onPressed: widget.onClose),
        title: Text(labels.calendarTitle),
      ),
      body: SafeArea(
        child: snapshot == null && widget.loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: widget.onReload,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(12),
                  children: [
                    ?widget.banner,
                    ...snapshot == null
                        ? [
                            Text(labels.dashboardUnavailable),
                            TextButton(
                              onPressed: widget.onReload,
                              child: Text(labels.retry),
                            ),
                          ]
                        : _calendar(snapshot),
                  ],
                ),
              ),
      ),
    );
  }

  List<Widget> _calendar(DashboardSnapshot snapshot) {
    final labels = context.l10n;
    final date = _view.date ?? snapshot.today;
    final period = _view.period;
    final firstWeekday = _material.firstDayOfWeekIndex;
    final previous = moveCalendar(date, period, -1, firstWeekday: firstWeekday);
    final next = moveCalendar(date, period, 1, firstWeekday: firstWeekday);
    final category = snapshot.groups.any((group) => group.id == _view.category)
        ? _view.category
        : '';
    final groups = snapshot.groups.where(
      (group) => category.isEmpty || group.id == category,
    );
    final types = {
      for (final group in groups)
        for (final deadline in group.deadlines)
          deadline.typeId:
              deadline.nameFor(_language) ?? labels.catalogNameUnavailable,
    };
    final type = types.containsKey(_view.type) ? _view.type : '';
    final events = <DateTime, List<_Event>>{};
    for (final group in groups) {
      for (final deadline in group.deadlines) {
        final end = deadline.endDate;
        final status = deadline.statusOn(snapshot.today);
        if (end == null ||
            (type.isNotEmpty && deadline.typeId != type) ||
            !_matches(status)) {
          continue;
        }
        (events[calendarDay(end)] ??= []).add((
          group: group,
          deadline: deadline,
          status: status,
        ));
      }
    }
    final heading = switch (period) {
      CalendarPeriod.day => _material.formatFullDate(date),
      CalendarPeriod.week => _weekLabel(date, firstWeekday),
      CalendarPeriod.month => _material.formatMonthYear(date),
      CalendarPeriod.year => _material.formatYear(date),
    };
    return [
      Wrap(
        spacing: 6,
        children: [
          for (final value in CalendarPeriod.values)
            ChoiceChip(
              label: Text(_periodLabel(value)),
              selected: period == value,
              onSelected: (_) => setState(() => _view.period = value),
            ),
        ],
      ),
      Row(
        children: [
          IconButton(
            tooltip: labels.calendarPrevious,
            onPressed: previous == null
                ? null
                : () => _select(previous, period),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Text(
              heading,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: labels.calendarNext,
            onPressed: next == null ? null : () => _select(next, period),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => setState(() => _view.date = null),
            child: Text(labels.calendarToday),
          ),
          TextButton.icon(
            onPressed: () => _jump(date),
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text(labels.calendarJump),
          ),
        ],
      ),
      ExpansionTile(
        title: Text(labels.calendarFilters),
        initiallyExpanded:
            category.isNotEmpty ||
            type.isNotEmpty ||
            _view.status != CalendarStatus.all,
        children: [
          _dropdown(
            labels.calendarCategory,
            category,
            {
              '': labels.calendarAll,
              for (final group in snapshot.groups) group.id: _groupName(group),
            },
            (value) => setState(() {
              _view.category = value;
              _view.type = '';
            }),
          ),
          _dropdown(labels.calendarType, type, {
            '': labels.calendarAll,
            ...types,
          }, (value) => setState(() => _view.type = value)),
          _dropdown(labels.calendarStatus, _view.status, {
            for (final value in CalendarStatus.values)
              value: _filterLabel(value),
          }, (value) => setState(() => _view.status = value)),
        ],
      ),
      if (widget.loading) const LinearProgressIndicator(),
      const SizedBox(height: 8),
      ...switch (period) {
        CalendarPeriod.day => _agenda(events[calendarDay(date)] ?? []),
        CalendarPeriod.year => [_year(date, events)],
        _ => _grid(date, period, firstWeekday, snapshot.today, events),
      },
    ];
  }

  Widget _dropdown<T>(
    String title,
    T value,
    Map<T, String> choices,
    ValueChanged<T> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: DropdownButtonFormField<T>(
      key: ValueKey((title, value)),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: title),
      items: [
        for (final choice in choices.entries)
          DropdownMenuItem(
            value: choice.key,
            child: Text(choice.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (next) {
        if (next != null) onChanged(next);
      },
    ),
  );

  String _weekLabel(DateTime date, int firstWeekday) {
    final days = calendarGrid(
      date,
      CalendarPeriod.week,
      firstWeekday,
    ).where(inCalendar);
    final first = formatDeadlineDate(context, days.first);
    final last = formatDeadlineDate(context, days.last);
    return '\u2066$first – $last\u2069';
  }

  List<Widget> _grid(
    DateTime date,
    CalendarPeriod period,
    int firstWeekday,
    DateTime today,
    Map<DateTime, List<_Event>> events,
  ) {
    final days = calendarGrid(date, period, firstWeekday);
    final weekday = DateFormat.EEEE(_language);
    bool visible(DateTime day) =>
        inCalendar(day) &&
        (period == CalendarPeriod.week || day.month == date.month);
    return [
      Row(
        children: [
          for (var column = 0; column < 7; column++)
            Expanded(
              child: Semantics(
                label: weekday.format(days[column]),
                excludeSemantics: true,
                child: Text(
                  _material.narrowWeekdays[(firstWeekday + column) % 7],
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
      ),
      for (var row = 0; row < days.length; row += 7)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final day in days.skip(row).take(7))
              Expanded(
                child: visible(day)
                    ? _dayCell(day, today, events[day] ?? [])
                    : const SizedBox(),
              ),
          ],
        ),
      if (!days.any((day) => visible(day) && events.containsKey(day)))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(context.l10n.calendarEmpty),
        ),
    ];
  }

  Widget _dayCell(DateTime day, DateTime today, List<_Event> events) {
    final theme = Theme.of(context);
    final compact = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final extra = events.length - 2;
    return Container(
      key: ValueKey(day),
      margin: const EdgeInsets.all(1),
      constraints: BoxConstraints(
        minHeight: MediaQuery.textScalerOf(context).scale(96),
      ),
      decoration: BoxDecoration(
        color: day == today
            ? theme.colorScheme.secondaryContainer
            : theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextButton(
            style: compact,
            onPressed: () => _select(day, CalendarPeriod.day),
            child: Semantics(
              label: _material.formatFullDate(day),
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_material.formatDecimal(day.day)),
              ),
            ),
          ),
          for (final event in events.take(2))
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Material(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(4),
                child: InkWell(
                  onTap: () => widget.onOpen(event.group, event.deadline),
                  child: Semantics(
                    button: true,
                    label:
                        '${_title(event)}, '
                        '${deadlineStatusLabel(context.l10n, event.status)}',
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 5,
                      ),
                      child: Row(
                        children: [
                          deadlineStatusIcon(context, event.status, size: 12),
                          const SizedBox(width: 2),
                          Expanded(
                            child: Text(
                              _title(event),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (extra > 0)
            TextButton(
              style: compact,
              onPressed: () => _select(day, CalendarPeriod.day),
              child: Semantics(
                label: context.l10n.calendarMore(extra),
                excludeSemantics: true,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('+${_material.formatDecimal(extra)}'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _agenda(List<_Event> events) => [
    if (events.isEmpty) Text(context.l10n.calendarEmpty),
    for (final event in events)
      Card(
        child: ListTile(
          leading: deadlineStatusIcon(context, event.status),
          title: Text(_title(event)),
          subtitle: Text(
            '${_groupName(event.group)} · '
            '${deadlineStatusLabel(context.l10n, event.status)}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => widget.onOpen(event.group, event.deadline),
        ),
      ),
  ];

  Widget _year(DateTime date, Map<DateTime, List<_Event>> events) {
    final counts = List<int>.filled(12, 0);
    for (final entry in events.entries) {
      if (entry.key.year == date.year) {
        counts[entry.key.month - 1] += entry.value.length;
      }
    }
    final monthName = DateFormat.MMMM(_language);
    return LayoutBuilder(
      builder: (context, constraints) => GridView.count(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        shrinkWrap: true,
        crossAxisCount: constraints.maxWidth < 380 ? 2 : 3,
        mainAxisExtent: MediaQuery.textScalerOf(context).scale(88),
        children: [
          for (var month = 1; month <= 12; month++)
            Card(
              child: InkWell(
                onTap: () => _select(
                  DateTime.utc(date.year, month),
                  CalendarPeriod.month,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        monthName.format(DateTime.utc(date.year, month)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        context.l10n.calendarEventCount(counts[month - 1]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CalendarJump extends StatefulWidget {
  const _CalendarJump({required this.initial});
  final DateTime initial;

  @override
  State<_CalendarJump> createState() => _CalendarJumpState();
}

class _CalendarJumpState extends State<_CalendarJump> {
  final _form = GlobalKey<FormState>();
  late final _year = TextEditingController(
    text: widget.initial.year.toString(),
  );
  late int _month = widget.initial.month;

  @override
  void dispose() {
    _year.dispose();
    super.dispose();
  }

  int? _readYear() => int.tryParse(
    String.fromCharCodes(
      _year.text.trim().codeUnits.map((code) {
        if (code >= 0x660 && code <= 0x669) return code - 0x660 + 0x30;
        if (code >= 0x6f0 && code <= 0x6f9) return code - 0x6f0 + 0x30;
        return code;
      }),
    ),
  );

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, DateTime.utc(_readYear()!, _month));
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final months = DateFormat.MMMM(
      Localizations.localeOf(context).languageCode,
    );
    return AlertDialog(
      title: Text(labels.calendarJump),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: _month,
                isExpanded: true,
                decoration: InputDecoration(labelText: labels.calendarMonth),
                items: [
                  for (var month = 1; month <= 12; month++)
                    DropdownMenuItem(
                      value: month,
                      child: Text(months.format(DateTime.utc(2000, month))),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) _month = value;
                },
              ),
              TextFormField(
                controller: _year,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(labelText: labels.calendarYear),
                validator: (_) {
                  final year = _readYear();
                  return year == null || year < 1 || year > 9999
                      ? labels.calendarInvalidYear
                      : null;
                },
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(labels.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(labels.calendarGo)),
      ],
    );
  }
}
