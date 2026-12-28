import 'dart:async';

import 'package:flutter/material.dart';

import '../catalog/catalog_icons.dart';
import '../catalog/catalog_repository.dart';
import '../catalog/category_copies.dart';
import '../l10n/l10n.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_screen.dart';
import '../notifications/push_registration.dart';
import 'deadline_calendar.dart';
import 'deadline_detail.dart';
import 'deadline_history.dart';
import 'deadline_labels.dart';
import 'deadline_models.dart';
import 'deadline_repository.dart';
import '../sync/live_updates.dart';
import '../sync/stale_banner.dart';
import '../tasks/my_tasks_section.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_settings.dart';
import '../theme/warm_widgets.dart';
import '../voice/voice_task_page.dart';
import '../whats_new/whats_new.dart';

enum _DashboardTab { home, calendar, notifications, history, profile }

class DeadlineDashboard extends StatefulWidget {
  const DeadlineDashboard({
    super.key,
    required this.repository,
    this.profile,
    this.ownerId,
    this.ownerLabel,
    this.onClose,
    this.canEdit = true,
    this.loadNotifications,
    this.push,
    this.whatsNew,
    this.copies,
    this.voice,
  });

  final DeadlineRepository repository;

  /// My tasks and voice-to-task; only on the signed-in user's own dashboard.
  final VoiceTasks? voice;

  /// Adds, renames and removes copies of a category, such as a second car.
  /// Only on the signed-in user's own dashboard.
  final CategoryCopyEditor? copies;
  final NotificationPageLoader? loadNotifications;

  /// Present only for the signed-in account's own dashboard.
  final PushRegistrar? push;

  /// The "What's new" bell; only on the signed-in user's own dashboard.
  final WhatsNewSource? whatsNew;
  final Widget? profile;
  final String? ownerId;
  final String? ownerLabel;
  final VoidCallback? onClose;
  final bool canEdit;

  @override
  State<DeadlineDashboard> createState() => _DeadlineDashboardState();
}

class _DeadlineDashboardState extends State<DeadlineDashboard>
    with WidgetsBindingObserver, LiveRefreshListener {
  final _navigator = GlobalKey<NavigatorState>();
  final _calendar = DeadlineCalendarView();
  DashboardSnapshot? _snapshot;
  var _news = const <WhatsNewItem>[];
  int _newsRequest = 0;

  /// What the user sees: their own dashboard leaves hidden categories out,
  /// an administrator looking at an account sees everything.
  DashboardSnapshot? get _visible =>
      widget.ownerId == null ? _snapshot?.withoutHidden() : _snapshot;

  Future<void> _loadNews() async {
    final source = widget.whatsNew;
    if (source == null) return;
    final request = ++_newsRequest;
    try {
      final news = await source.load();
      if (mounted && request == _newsRequest) setState(() => _news = news);
    } catch (_) {
      // The bell keeps its last state while offline.
    }
  }

  ({
    DashboardGroup group,
    DashboardDeadline deadline,
    DateTime today,
    bool editing,
  })?
  _selection;
  Timer? _midnight;
  Timer? _calendarRefresh;
  int _request = 0;
  var _tab = _DashboardTab.home;
  bool _foreground = true;
  bool _loading = true;
  DateTime? _loadedAt;
  bool _stale = false;
  final _pushes = ValueNotifier(0);
  final _taskChanges = ValueNotifier(0);
  final _subscriptions = <StreamSubscription<Object>>[];
  PushOpen? _pendingOpen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_reload());
    final push = widget.push;
    if (push != null) {
      _subscriptions
        ..add(push.opened.listen(_openFromPush))
        ..add(push.foreground.listen(_showAlert));
      unawaited(_startPush(push));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _midnight?.cancel();
    _calendarRefresh?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _pushes.dispose();
    _taskChanges.dispose();
    super.dispose();
  }

  Future<void> _openVoice(VoiceTasks voice) async {
    final saved = await openVoiceTasks(context, voice);
    if (!mounted || saved == null || saved == 0) return;
    _taskChanges.value++;
    // Voice may also have set dates or added items.
    unawaited(_reload());
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(context.l10n.voiceSavedAll(saved.toString()))),
      );
  }

  List<_DashboardTab> get _tabs => [
    _DashboardTab.home,
    _DashboardTab.calendar,
    if (widget.loadNotifications != null) _DashboardTab.notifications,
    _DashboardTab.history,
    if (widget.profile != null) _DashboardTab.profile,
  ];

  Future<void> _startPush(PushRegistrar push) async {
    try {
      // Refresh the binding and token on every authenticated open.
      await push.sync();
    } catch (_) {}
    try {
      final open = await push.initialOpen();
      if (open != null) _openFromPush(open);
    } catch (_) {}
  }

  void _openFromPush(PushOpen open) {
    _pendingOpen = open;
    unawaited(_reload());
  }

  void _resolvePendingOpen(DashboardSnapshot snapshot) {
    final open = _pendingOpen;
    if (open == null) return;
    _pendingOpen = null;
    for (final group in snapshot.groups) {
      for (final deadline in group.deadlines) {
        if (deadline.id == open.deadlineId) {
          _navigator.currentState?.popUntil((route) => route.isFirst);
          _open(group, deadline, false);
          return;
        }
      }
    }
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(context.l10n.notificationsDeadlineUnavailable)),
      );
  }

  void _showAlert(PushAlert alert) {
    _pushes.value++;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final open = alert.open;
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          [alert.title, alert.body].where((t) => t.isNotEmpty).join('\n'),
        ),
        persist: false,
        duration: const Duration(seconds: 6),
        action: open == null
            ? null
            : SnackBarAction(
                label: DeadlineDetailLabel.details.of(context),
                onPressed: () => _openFromPush(open),
              ),
      ),
    );
  }

  @override
  void onLiveRefresh() => unawaited(_reload());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) unawaited(_reload());
  }

  void _selectTab(_DashboardTab tab) {
    if (_tab == tab) return;
    _calendarRefresh?.cancel();
    setState(() => _tab = tab);
    if (tab == _DashboardTab.calendar) {
      unawaited(_reload());
      _calendarRefresh = Timer.periodic(const Duration(seconds: 60), (_) {
        if (_foreground && _selection == null && !_loading) {
          unawaited(_reload());
        }
      });
    }
  }

  Future<void> _reload() async {
    unawaited(_loadNews());
    final request = ++_request;
    final elapsed = Stopwatch()..start();
    _midnight?.cancel();
    setState(() => _loading = true);
    try {
      final snapshot = await widget.repository.loadDashboard(
        ownerId: widget.ownerId,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _snapshot = snapshot;
        _loading = false;
        _loadedAt = DateTime.now();
        _stale = false;
        final selection = _selection;
        if (selection != null &&
            !snapshot.groups.any(
              (group) => group.deadlines.any(
                (deadline) => deadline.id == selection.deadline.id,
              ),
            )) {
          _selection = null;
        }
      });
      _resolvePendingOpen(snapshot);
      final nextDayAt = snapshot.nextDayAt;
      final serverNow = snapshot.serverNow;
      if (nextDayAt != null && serverNow != null) {
        final delay = nextDayAt.difference(serverNow) - elapsed.elapsed;
        _midnight = Timer(delay.isNegative ? Duration.zero : delay, () {
          unawaited(_reload());
        });
      }
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        if (_snapshot != null && !isAccessDenial(error)) {
          // Keep the last server copy, clearly labelled, while offline.
          _stale = true;
          return;
        }
        _snapshot = null;
        _selection = null;
        _loadedAt = null;
        _stale = false;
      });
    }
  }

  void _back() {
    final navigator = _navigator.currentState;
    if (navigator != null && navigator.canPop()) {
      unawaited(navigator.maybePop());
    } else if (_selection != null) {
      setState(() => _selection = null);
    } else if (_tab != _DashboardTab.home) {
      _selectTab(_DashboardTab.home);
    } else {
      widget.onClose?.call();
    }
  }

  void _open(DashboardGroup group, DashboardDeadline deadline, bool editing) {
    final today = _snapshot?.today;
    if (today == null) return;
    setState(
      () => _selection = (
        group: group,
        deadline: deadline,
        today: today,
        editing: editing,
      ),
    );
  }

  /// For categories with several copies, the copy each deadline belongs to,
  /// so history can say "Insurance · Clio" rather than just "Insurance".
  Map<String, String> _copyLabels(String language) {
    final groups = _snapshot?.groups ?? const <DashboardGroup>[];
    final counts = copyCounts(groups);
    return {
      for (final group in groups)
        if ((counts[group.templateId] ?? 0) > 1)
          if (group.nameFor(language) case final name?)
            for (final deadline in group.deadlines) deadline.id: name,
    };
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop:
        _selection == null &&
        _tab == _DashboardTab.home &&
        widget.onClose == null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: Navigator(
      key: _navigator,
      pages: [MaterialPage(child: Builder(builder: _page))],
      onDidRemovePage: (_) {},
    ),
  );

  Widget? get _banner => switch ((_stale, _loadedAt)) {
    (true, final DateTime at) => StaleBanner(
      loadedAt: at,
      onRetry: () => unawaited(_reload()),
    ),
    _ => null,
  };

  Widget _page(BuildContext context) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final selection = _selection;
    if (selection != null) {
      return DeadlineDetailScreen(
        key: ValueKey(selection.deadline.id),
        repository: widget.repository,
        deadline: selection.deadline,
        today: selection.today,
        groupName: selection.group.nameFor(language),
        ownerId: widget.ownerId,
        canEdit: widget.canEdit,
        canEditDetails: widget.canEdit,
        startEditing: selection.editing,
        onClose: _back,
        onChanged: () {
          if (mounted) unawaited(_reload());
        },
      );
    }

    final body = switch (_tab) {
      _DashboardTab.calendar => DeadlineCalendar(
        snapshot: _visible,
        loading: _loading,
        view: _calendar,
        banner: _banner,
        onReload: _reload,
        onOpen: (group, deadline) => _open(group, deadline, false),
        onClose: widget.onClose == null ? null : _back,
      ),
      _DashboardTab.history => DeadlineHistoryScreen(
        repository: widget.repository,
        ownerId: widget.ownerId,
        deadlines: {
          for (final group in _snapshot?.groups ?? <DashboardGroup>[])
            for (final deadline in group.deadlines) deadline.id: deadline,
        },
        categoryLabels: _copyLabels(
          Localizations.localeOf(context).languageCode,
        ),
        onClose: widget.onClose == null ? null : _back,
      ),
      _DashboardTab.notifications => NotificationHistoryScreen(
        load: widget.loadNotifications!,
        ownerId: widget.ownerId,
        registrar: widget.push,
        refresh: _pushes,
        onOpen: (id) => _openFromPush(PushOpen(id)),
        onClose: widget.onClose == null ? null : _back,
      ),
      _DashboardTab.profile => widget.profile!,
      _DashboardTab.home => _DashboardHome(
        snapshot: _visible,
        all: _snapshot,
        copies: widget.canEdit ? widget.copies : null,
        onCopiesChanged: () {
          if (mounted) unawaited(_reload());
        },
        hiddenCount: widget.ownerId == null ? _snapshot?.hiddenCount ?? 0 : 0,
        myTasks: switch (widget.voice) {
          final voice? when widget.ownerId == null => MyTasksSection(
            store: voice.tasks,
            refresh: _taskChanges,
          ),
          _ => null,
        },
        onVoice: switch (widget.voice) {
          final voice? when widget.ownerId == null => () => _openVoice(voice),
          _ => null,
        },
        actions: [
          if (widget.whatsNew case final source?)
            WhatsNewButton(
              items: _news,
              source: source,
              onChanged: () {
                if (mounted) unawaited(_reload());
              },
            ),
        ],
        loading: _loading,
        banner: _banner,
        onReload: _reload,
        onOpen: _open,
        ownerLabel: widget.ownerLabel,
        onClose: widget.onClose == null ? null : _back,
        canEdit: widget.canEdit,
      ),
    };

    final wide =
        MediaQuery.sizeOf(context).width >= SmartDeadlineTheme.railBreakpoint;
    final palette = DeadlineStatusPalette.of(context);
    final selectedIndex = _tabs.indexOf(_tab);

    if (wide) {
      return Scaffold(
        backgroundColor: scaffoldCanvasColor(context),
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) => _selectTab(_tabs[index]),
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final tab in _tabs)
                  switch (tab) {
                    _DashboardTab.home => NavigationRailDestination(
                      icon: const Icon(Icons.home_outlined),
                      selectedIcon: const Icon(Icons.home),
                      label: Text(labels.dashboardHome),
                    ),
                    _DashboardTab.calendar => NavigationRailDestination(
                      icon: const Icon(Icons.calendar_month_outlined),
                      selectedIcon: const Icon(Icons.calendar_month),
                      label: Text(labels.calendarTitle),
                    ),
                    _DashboardTab.notifications => NavigationRailDestination(
                      icon: const Icon(Icons.notifications_outlined),
                      selectedIcon: const Icon(Icons.notifications),
                      label: Text(labels.notificationsNavLabel),
                    ),
                    _DashboardTab.history => NavigationRailDestination(
                      icon: const Icon(Icons.history),
                      selectedIcon: const Icon(Icons.history),
                      label: Text(labels.dashboardHistory),
                    ),
                    _DashboardTab.profile => NavigationRailDestination(
                      icon: const Icon(Icons.person_outline),
                      selectedIcon: const Icon(Icons.person),
                      label: Text(labels.dashboardProfile),
                    ),
                  },
              ],
            ),
            VerticalDivider(width: 1, thickness: 1, color: palette.cardBorder),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: scaffoldCanvasColor(context),
      body: body,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.cardBorder)),
        ),
        child: NavigationBar(
          selectedIndex: selectedIndex,
          onDestinationSelected: (index) => _selectTab(_tabs[index]),
          destinations: [
            for (final tab in _tabs)
              switch (tab) {
                _DashboardTab.home => NavigationDestination(
                  icon: const Icon(Icons.home_outlined),
                  selectedIcon: const Icon(Icons.home),
                  label: labels.dashboardHome,
                ),
                _DashboardTab.calendar => NavigationDestination(
                  icon: const Icon(Icons.calendar_month_outlined),
                  selectedIcon: const Icon(Icons.calendar_month),
                  label: labels.calendarTitle,
                ),
                _DashboardTab.notifications => NavigationDestination(
                  icon: const Icon(Icons.notifications_outlined),
                  selectedIcon: const Icon(Icons.notifications),
                  label: labels.notificationsNavLabel,
                  tooltip: labels.notificationsTitle,
                ),
                _DashboardTab.history => NavigationDestination(
                  icon: const Icon(Icons.history),
                  selectedIcon: const Icon(Icons.history),
                  label: labels.dashboardHistory,
                ),
                _DashboardTab.profile => NavigationDestination(
                  icon: const Icon(Icons.person_outline),
                  selectedIcon: const Icon(Icons.person),
                  label: labels.dashboardProfile,
                ),
              },
          ],
        ),
      ),
    );
  }
}

class _DashboardHome extends StatelessWidget {
  const _DashboardHome({
    required this.snapshot,
    required this.loading,
    this.all,
    this.copies,
    this.onCopiesChanged,
    this.hiddenCount = 0,
    this.myTasks,
    this.onVoice,
    this.actions = const [],
    this.banner,
    required this.onReload,
    required this.onOpen,
    this.ownerLabel,
    this.onClose,
    required this.canEdit,
  });

  final DashboardSnapshot? snapshot;

  /// Every category, hidden ones included, to count copies.
  final DashboardSnapshot? all;
  final CategoryCopyEditor? copies;
  final VoidCallback? onCopiesChanged;
  final bool loading;
  final int hiddenCount;

  /// "My tasks", shown above the categories.
  final Widget? myTasks;

  /// Opens voice-to-task from the microphone button.
  final VoidCallback? onVoice;
  final List<Widget> actions;
  final Widget? banner;
  final Future<void> Function() onReload;
  final void Function(DashboardGroup, DashboardDeadline, bool) onOpen;
  final String? ownerLabel;
  final VoidCallback? onClose;
  final bool canEdit;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final data = snapshot;
    final wide =
        MediaQuery.sizeOf(context).width >= SmartDeadlineTheme.railBreakpoint;
    return Scaffold(
      backgroundColor: scaffoldCanvasColor(context),
      appBar: wide
          ? null
          : AppBar(
              automaticallyImplyLeading: false,
              leading: onClose == null ? null : BackButton(onPressed: onClose),
              title: Text(labels.dashboardTitle),
              actions: actions,
            ),
      // The update circle sits bottom left in every language, so the
      // microphone stays bottom right, in Arabic too.
      floatingActionButtonLocation: const BottomRightFabLocation(),
      floatingActionButton: onVoice == null
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('voice-open'),
              tooltip: labels.voiceTitle,
              icon: const Icon(Icons.mic),
              label: Text(labels.voiceButton),
              onPressed: onVoice,
            ),
      body: SafeArea(
        child: data == null && loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: onReload,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      // Room under the last card so it can scroll clear of the
                      // microphone and the update circle.
                      padding: EdgeInsets.fromLTRB(
                        16,
                        wide ? 20 : 8,
                        16,
                        onVoice == null ? 84 : 112,
                      ),
                      children: [
                        if (wide)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Row(
                              children: [
                                if (onClose != null) ...[
                                  BackButton(onPressed: onClose),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Semantics(
                                    header: true,
                                    child: Text(
                                      labels.dashboardTitle,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                  ),
                                ),
                                ...actions,
                              ],
                            ),
                          ),
                        if (ownerLabel case final owner?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              owner,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ?banner,
                        if (loading)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: LinearProgressIndicator(),
                          ),
                        if (data == null) ...[
                          ?myTasks,
                          WarmEmptyCard(
                            icon: Icons.cloud_off_outlined,
                            message: labels.dashboardUnavailable,
                            action: FilledButton.tonal(
                              onPressed: onReload,
                              child: Text(labels.retry),
                            ),
                          ),
                        ] else
                          ..._groups(context, data),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  List<Widget> _groups(BuildContext context, DashboardSnapshot data) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final copiesPerCategory = _copyCounts;
    final addable = copies == null
        ? const <CopyableCategory>[]
        : _addable(language);
    final counts = {for (final status in DeadlineStatus.values) status: 0};
    final attention = <({DashboardGroup group, DashboardDeadline deadline})>[];
    for (final group in data.groups) {
      for (final deadline in group.deadlines) {
        final status = deadline.statusOn(data.today);
        counts.update(status, (count) => count + 1);
        if (status == DeadlineStatus.urgent ||
            status == DeadlineStatus.expired) {
          attention.add((group: group, deadline: deadline));
        }
      }
    }
    attention.sort(
      (a, b) => a.deadline.endDate!.compareTo(b.deadline.endDate!),
    );
    final totalCount = counts.values.fold(0, (sum, count) => sum + count);
    final metrics = [
      (label: labels.dashboardTotal, count: totalCount, status: null),
      for (final status in const [
        DeadlineStatus.expired,
        DeadlineStatus.urgent,
        DeadlineStatus.upcoming,
        DeadlineStatus.valid,
        DeadlineStatus.unconfigured,
      ])
        (
          label: deadlineStatusLabel(labels, status),
          count: counts[status]!,
          status: status,
        ),
    ];
    final palette = DeadlineStatusPalette.of(context);
    final summaryTone = counts[DeadlineStatus.expired]! > 0
        ? palette.expired
        : counts[DeadlineStatus.urgent]! > 0
        ? palette.urgent
        : palette.valid;
    return [
      Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      labels.calendarEventCount(totalCount),
                      style: tabularStyle(
                        Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  if (attention.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: summaryTone.background,
                        borderRadius: BorderRadius.circular(
                          SmartDeadlineTheme.pillRadius,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            deadlineStatusIconData(
                              counts[DeadlineStatus.expired]! > 0
                                  ? DeadlineStatus.expired
                                  : DeadlineStatus.urgent,
                            ),
                            size: 14,
                            color: summaryTone.foreground,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            MaterialLocalizations.of(context)
                                .formatDecimal(attention.length),
                            style:
                                tabularStyle(
                                  Theme.of(context).textTheme.labelMedium,
                                ).copyWith(
                                  color: summaryTone.foreground,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 520 ? 3 : 2;
                  const gap = 8.0;
                  final tileWidth =
                      (constraints.maxWidth - gap * (columns - 1)) / columns;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final m in metrics)
                        SizedBox(
                          width: tileWidth,
                          child: _metric(
                            context,
                            m.label,
                            m.count,
                            status: m.status,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
      if (attention.isNotEmpty) ...[
        WarmSectionHeader(title: labels.dashboardAttention, topPadding: 6),
        for (final entry in attention.take(4))
          _AttentionCard(
            group: entry.group,
            deadline: entry.deadline,
            today: data.today,
            onOpen: () => onOpen(entry.group, entry.deadline, false),
            onRenew: canEdit
                ? () => onOpen(entry.group, entry.deadline, true)
                : null,
          ),
      ],
      ?myTasks,
      if (data.groups.isEmpty && hiddenCount == 0)
        WarmEmptyCard(
          icon: Icons.folder_open_outlined,
          message: labels.dashboardEmpty,
        ),
      for (final group in data.groups)
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            key: PageStorageKey(group.id),
            initiallyExpanded: data.groups.length == 1,
            leading: WarmIconBadge(icon: catalogIcon(group.icon)),
            title: Text(
              group.nameFor(language) ?? labels.catalogNameUnavailable,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            subtitle: _categorySubtitle(context, group, data.today, language),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (copies case final editor?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _copyActions(
                    context,
                    editor,
                    group,
                    counts: copiesPerCategory,
                  ),
                ),
              if (group.deadlines.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    labels.dashboardNoDocuments,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              for (var i = 0; i < group.deadlines.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _DeadlineCard(
                  key: ValueKey(group.deadlines[i].id),
                  deadline: group.deadlines[i],
                  today: data.today,
                  onDetails: () => onOpen(group, group.deadlines[i], false),
                  onEdit: canEdit
                      ? () => onOpen(group, group.deadlines[i], true)
                      : null,
                ),
              ],
            ],
          ),
        ),
      if (copies case final editor? when addable.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 12),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('add-copy'),
              icon: const Icon(Icons.add),
              label: Text(labels.copyAddAnother),
              onPressed: () => _add(context, editor, addable),
            ),
          ),
        ),
      if (hiddenCount > 0)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(
            children: [
              Icon(
                Icons.visibility_off_outlined,
                size: 18,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  labels.dashboardHiddenCategories(hiddenCount),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Map<String?, int> get _copyCounts =>
      copyCounts((all ?? snapshot)?.groups ?? const []);

  /// One entry per category the user has, to add another copy of it.
  List<CopyableCategory> _addable(String language) {
    final seen = <String>{};
    return [
      for (final group in (all ?? snapshot)?.groups ?? <DashboardGroup>[])
        if (group.templateId case final id? when seen.add(id))
          CopyableCategory(
            templateId: id,
            icon: group.icon,
            name:
                group.categoryNameFor(language) ??
                group.nameFor(language) ??
                '',
          ),
    ];
  }

  /// Collapsed category metadata: custom-copy category name (when renamed),
  /// total deadline count, and urgency/valid breakdown.
  Widget? _categorySubtitle(
    BuildContext context,
    DashboardGroup group,
    DateTime today,
    String language,
  ) {
    final labels = context.l10n;
    final material = MaterialLocalizations.of(context);
    final category = group.customName ? group.categoryNameFor(language) : null;
    final shownCategory =
        category != null && category != group.nameFor(language)
        ? category
        : null;
    var expired = 0;
    var urgent = 0;
    var upcoming = 0;
    for (final deadline in group.deadlines) {
      switch (deadline.statusOn(today)) {
        case DeadlineStatus.expired:
          expired++;
        case DeadlineStatus.urgent:
          urgent++;
        case DeadlineStatus.upcoming:
          upcoming++;
        case DeadlineStatus.valid || DeadlineStatus.unconfigured:
          break;
      }
    }
    final parts = <String>[
      labels.calendarEventCount(group.deadlines.length),
      if (expired > 0)
        '${deadlineStatusLabel(labels, DeadlineStatus.expired)} ${material.formatDecimal(expired)}',
      if (urgent > 0)
        '${deadlineStatusLabel(labels, DeadlineStatus.urgent)} ${material.formatDecimal(urgent)}',
      if (expired == 0 && urgent == 0 && upcoming > 0)
        '${deadlineStatusLabel(labels, DeadlineStatus.upcoming)} ${material.formatDecimal(upcoming)}',
    ];
    final palette = DeadlineStatusPalette.of(context);
    final highlightColor = expired > 0
        ? palette.expired.foreground
        : urgent > 0
        ? palette.urgent.foreground
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final summary = Text(
      parts.join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: tabularStyle(Theme.of(context).textTheme.bodySmall).copyWith(
        color: highlightColor,
        fontWeight: expired > 0 || urgent > 0 ? FontWeight.w600 : null,
      ),
    );
    if (shownCategory == null) return summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(shownCategory, style: Theme.of(context).textTheme.bodySmall),
        summary,
      ],
    );
  }

  Future<void> _add(
    BuildContext context,
    CategoryCopyEditor editor,
    List<CopyableCategory> addable, {
    String? templateId,
  }) async {
    final name = await showAddCopyDialog(
      context,
      editor: editor,
      categories: addable,
      initialTemplateId: templateId,
    );
    if (name == null || !context.mounted) return;
    onCopiesChanged?.call();
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(context.l10n.copyAdded(name))));
  }

  Widget _copyActions(
    BuildContext context,
    CategoryCopyEditor editor,
    DashboardGroup group, {
    required Map<String?, int> counts,
  }) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final name = group.nameFor(language) ?? labels.catalogNameUnavailable;
    return Wrap(
      spacing: 4,
      children: [
        TextButton.icon(
          key: ValueKey('rename:${group.id}'),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: Text(labels.copyRename),
          onPressed: () async {
            final saved = await showRenameCopyDialog(
              context,
              editor: editor,
              instanceId: group.id,
              currentName: name,
            );
            if (saved != null) onCopiesChanged?.call();
          },
        ),
        if (group.templateId case final templateId?)
          TextButton.icon(
            key: ValueKey('add-like:${group.id}'),
            icon: const Icon(Icons.add, size: 18),
            label: Text(labels.copyAddAnother),
            onPressed: () => _add(
              context,
              editor,
              _addable(language),
              templateId: templateId,
            ),
          ),
        if ((counts[group.templateId] ?? 0) > 1)
          TextButton.icon(
            key: ValueKey('remove:${group.id}'),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(labels.copyRemove),
            onPressed: () async {
              final removed = await confirmRemoveCopy(
                context,
                editor: editor,
                instanceId: group.id,
                name: name,
              );
              if (removed) onCopiesChanged?.call();
            },
          ),
      ],
    );
  }

  Widget _metric(
    BuildContext context,
    String label,
    int count, {
    DeadlineStatus? status,
  }) {
    final palette = DeadlineStatusPalette.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final statusTone = status == null ? null : palette.forStatus(status);
    final activeTone = count > 0 ? statusTone : null;
    final bg = activeTone?.background ?? palette.insetSurface;
    final fg = activeTone?.foreground ?? scheme.onSurface;
    final iconColor = statusTone?.foreground ?? scheme.primary;
    final formatted = MaterialLocalizations.of(context).formatDecimal(count);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(SmartDeadlineTheme.insetRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                status == null
                    ? Icons.layers_outlined
                    : deadlineStatusIconData(status),
                size: 16,
                color: iconColor,
              ),
              const Spacer(),
              Text(
                formatted,
                style: tabularStyle(theme.textTheme.titleLarge).copyWith(
                  fontSize: 20,
                  height: 1.05,
                  color: fg,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: activeTone?.foreground ?? scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextSpan(
                  text: ' $formatted',
                  style: const TextStyle(
                    fontSize: 0.01,
                    color: Colors.transparent,
                  ),
                ),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _AttentionCard extends StatelessWidget {
  const _AttentionCard({
    required this.group,
    required this.deadline,
    required this.today,
    required this.onOpen,
    this.onRenew,
  });

  final DashboardGroup group;
  final DashboardDeadline deadline;
  final DateTime today;
  final VoidCallback onOpen;
  final VoidCallback? onRenew;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    final status = deadline.statusOn(today);
    final tone = DeadlineStatusPalette.of(context).forStatus(status);
    final days = deadline.remainingDays(today);
    final dayText = days == null
        ? null
        : days < 0
        ? labels.dashboardOverdue(-days)
        : labels.dashboardRemaining(days);
    final groupTitle = group.nameFor(language) ?? labels.catalogNameUnavailable;
    final endText = deadline.endDate == null
        ? null
        : formatDeadlineDate(context, deadline.endDate!);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  WarmIconBadge(
                    icon: catalogIcon(deadline.icon ?? group.icon),
                    foreground: tone.foreground,
                    background: tone.background,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          deadline.nameFor(language) ??
                              labels.catalogNameUnavailable,
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          endText == null
                              ? groupTitle
                              : '$groupTitle · \u2066$endText\u2069',
                          style: tabularStyle(theme.textTheme.bodySmall),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  WarmStatusPill(
                    tone: tone,
                    icon: deadlineStatusIconData(status),
                    label: deadlineStatusLabel(labels, status),
                    trailing: dayText,
                  ),
                  if (onRenew != null)
                    FilledButton(
                      onPressed: onRenew,
                      child: Text(labels.dashboardRenew),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeadlineCard extends StatelessWidget {
  const _DeadlineCard({
    super.key,
    required this.deadline,
    required this.today,
    required this.onDetails,
    this.onEdit,
  });

  final DashboardDeadline deadline;
  final DateTime today;
  final VoidCallback onDetails;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    final days = deadline.remainingDays(today);
    final status = deadline.statusOn(today);
    final tone = DeadlineStatusPalette.of(context).forStatus(status);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              WarmIconBadge(
                icon: catalogIcon(deadline.icon),
                size: 36,
                iconSize: 18,
                foreground: tone.foreground,
                background: tone.background,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  deadline.nameFor(language) ?? labels.catalogNameUnavailable,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              WarmStatusPill(
                tone: tone,
                icon: deadlineStatusIconData(status),
                label: deadlineStatusLabel(labels, status),
              ),
              if (days != null)
                Text(
                  days < 0
                      ? labels.dashboardOverdue(-days)
                      : labels.dashboardRemaining(days),
                  style: tabularStyle(theme.textTheme.bodyMedium).copyWith(
                    color:
                        status == DeadlineStatus.urgent ||
                            status == DeadlineStatus.expired
                        ? tone.foreground
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          if (deadline.startDate case final start?) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 20,
              runSpacing: 6,
              children: [
                _DateValue(
                  label: labels.dashboardStart,
                  value: formatDeadlineDate(context, start),
                ),
                _DateValue(
                  label: labels.dashboardEnd,
                  value: formatDeadlineDate(context, deadline.endDate!),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              TextButton(
                onPressed: onDetails,
                child: Text(labels.dashboardDetails),
              ),
              if (onEdit != null)
                FilledButton.tonal(
                  onPressed: onEdit,
                  child: Text(
                    days == null
                        ? labels.dashboardSetDeadline
                        : labels.dashboardRenew,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DateValue extends StatelessWidget {
  const _DateValue({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        const SizedBox(height: 2),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: tabularStyle(theme.textTheme.bodyMedium)
              .copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// How many copies the user has of each category.
Map<String?, int> copyCounts(Iterable<DashboardGroup> groups) {
  final counts = <String?, int>{};
  for (final group in groups) {
    if (group.templateId == null) continue;
    counts.update(group.templateId, (count) => count + 1, ifAbsent: () => 1);
  }
  return counts;
}

/// The floating button's usual place at the bottom right, whatever the text
/// direction. The update circle owns the bottom left corner.
class BottomRightFabLocation extends FloatingActionButtonLocation {
  const BottomRightFabLocation();

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) {
    final standard = FloatingActionButtonLocation.endFloat.getOffset(geometry);
    final x =
        geometry.scaffoldSize.width -
        geometry.minInsets.right -
        kFloatingActionButtonMargin -
        geometry.floatingActionButtonSize.width;
    return Offset(x, standard.dy);
  }

  @override
  String toString() => 'BottomRightFabLocation';
}
