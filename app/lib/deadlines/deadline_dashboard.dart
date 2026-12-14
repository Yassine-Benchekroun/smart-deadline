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

    return Scaffold(
      body: switch (_tab) {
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
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabs.indexOf(_tab),
        onDestinationSelected: (index) => _selectTab(_tabs[index]),
        destinations: [
          for (final tab in _tabs)
            switch (tab) {
              _DashboardTab.home => NavigationDestination(
                icon: const Icon(Icons.home_outlined),
                label: labels.dashboardHome,
              ),
              _DashboardTab.calendar => NavigationDestination(
                icon: const Icon(Icons.calendar_month_outlined),
                label: labels.calendarTitle,
              ),
              _DashboardTab.notifications => NavigationDestination(
                icon: const Icon(Icons.notifications_outlined),
                label: labels.notificationsNavLabel,
                tooltip: labels.notificationsTitle,
              ),
              _DashboardTab.history => NavigationDestination(
                icon: const Icon(Icons.history),
                label: labels.dashboardHistory,
              ),
              _DashboardTab.profile => NavigationDestination(
                icon: const Icon(Icons.person_outline),
                label: labels.dashboardProfile,
              ),
            },
        ],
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
    return Scaffold(
      appBar: AppBar(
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
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  // Room under the last card so it can scroll clear of the
                  // microphone and the update circle.
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    onVoice == null ? 80 : 104,
                  ),
                  children: [
                    if (ownerLabel case final owner?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          owner,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ?banner,
                    if (loading) const LinearProgressIndicator(),
                    ?myTasks,
                    if (data == null) ...[
                      Text(labels.dashboardUnavailable),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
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
    return [
      Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              _metric(
                context,
                labels.dashboardTotal,
                counts.values.fold(0, (sum, count) => sum + count),
              ),
              for (final status in const [
                DeadlineStatus.urgent,
                DeadlineStatus.expired,
                DeadlineStatus.valid,
                DeadlineStatus.upcoming,
                DeadlineStatus.unconfigured,
              ])
                _metric(
                  context,
                  deadlineStatusLabel(labels, status),
                  counts[status]!,
                  status: status,
                ),
            ],
          ),
        ),
      ),
      if (attention.isNotEmpty) ...[
        Semantics(
          header: true,
          child: Text(
            labels.dashboardAttention,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final entry in attention.take(4))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: deadlineStatusIcon(
              context,
              entry.deadline.statusOn(data.today),
            ),
            title: Text(
              entry.deadline.nameFor(language) ?? labels.catalogNameUnavailable,
            ),
            subtitle: Text(
              entry.group.nameFor(language) ?? labels.catalogNameUnavailable,
            ),
            onTap: () => onOpen(entry.group, entry.deadline, false),
          ),
        const SizedBox(height: 12),
      ],
      if (data.groups.isEmpty && hiddenCount == 0) Text(labels.dashboardEmpty),
      for (final group in data.groups)
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ExpansionTile(
            key: PageStorageKey(group.id),
            initiallyExpanded: data.groups.length == 1,
            leading: Icon(catalogIcon(group.icon)),
            title: Text(
              group.nameFor(language) ?? labels.catalogNameUnavailable,
            ),
            subtitle: _categoryLine(group, language),
            childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (copies case final editor?)
                _copyActions(context, editor, group, counts: copiesPerCategory),
              if (group.deadlines.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(labels.dashboardNoDocuments),
                ),
              for (final deadline in group.deadlines)
                _DeadlineCard(
                  key: ValueKey(deadline.id),
                  deadline: deadline,
                  today: data.today,
                  onDetails: () => onOpen(group, deadline, false),
                  onEdit: canEdit ? () => onOpen(group, deadline, true) : null,
                ),
            ],
          ),
        ),
      if (copies case final editor? when addable.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: OutlinedButton.icon(
            key: const ValueKey('add-copy'),
            icon: const Icon(Icons.add),
            label: Text(labels.copyAddAnother),
            onPressed: () => _add(context, editor, addable),
          ),
        ),
      if (hiddenCount > 0)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              const Icon(Icons.visibility_off_outlined, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(labels.dashboardHiddenCategories(hiddenCount)),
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

  /// Under a renamed copy, the category it belongs to ("Vehicle").
  Widget? _categoryLine(DashboardGroup group, String language) {
    if (!group.customName) return null;
    final category = group.categoryNameFor(language);
    if (category == null || category == group.nameFor(language)) return null;
    return Text(category);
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
  }) => Chip(
    avatar: status == null
        ? null
        : deadlineStatusIcon(context, status, size: 18),
    label: Text(
      '$label ${MaterialLocalizations.of(context).formatDecimal(count)}',
    ),
  );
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
    final days = deadline.remainingDays(today);
    final status = deadline.statusOn(today);
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(catalogIcon(deadline.icon)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    deadline.nameFor(language) ?? labels.catalogNameUnavailable,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                deadlineStatusIcon(context, status, size: 18),
                Text(deadlineStatusLabel(labels, status)),
                if (days != null)
                  Text(
                    days < 0
                        ? labels.dashboardOverdue(-days)
                        : labels.dashboardRemaining(days),
                  ),
              ],
            ),
            if (deadline.startDate case final start?) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                runSpacing: 4,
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
            Wrap(
              spacing: 8,
              runSpacing: 4,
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
      ),
    );
  }
}

class _DateValue extends StatelessWidget {
  const _DateValue({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      Text(value, textDirection: TextDirection.ltr),
    ],
  );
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
