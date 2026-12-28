import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';
import '../notifications/notification_screen.dart';
import '../sync/live_updates.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_settings.dart';
import '../theme/warm_widgets.dart';
import 'admin_data.dart';

enum AdminSection { overview, accounts, categories, activity }

/// Administrator navigation: overview, accounts, categories and activity.
/// Per-account deadlines and histories open from the accounts list; rule
/// overrides live with their category or deadline type.
class AdminShell extends StatefulWidget {
  const AdminShell({
    super.key,
    required this.data,
    required this.accounts,
    required this.section,
    required this.onSection,
    this.catalog,
    this.ruleEditor,
  });

  final AdminData data;
  final AdminSection section;
  final ValueChanged<AdminSection> onSection;
  final Widget accounts;
  final Widget Function(VoidCallback close)? catalog;

  /// Opens the global reminder rule editor.
  final WidgetBuilder? ruleEditor;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  AdminSection get _section => widget.section;

  List<AdminSection> get _sections => [
    AdminSection.overview,
    AdminSection.accounts,
    if (widget.catalog != null) AdminSection.categories,
    AdminSection.activity,
  ];

  void _select(AdminSection section) => widget.onSection(section);

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final palette = DeadlineStatusPalette.of(context);
    final selectedIndex = _sections.indexOf(_section);
    final wide =
        MediaQuery.sizeOf(context).width >= SmartDeadlineTheme.railBreakpoint;
    final body = switch (_section) {
      AdminSection.overview => AdminOverviewScreen(
        data: widget.data,
        ruleEditor: widget.ruleEditor,
        onOpen: _select,
      ),
      AdminSection.accounts => widget.accounts,
      AdminSection.categories => widget.catalog!(
        () => _select(AdminSection.overview),
      ),
      AdminSection.activity => AdminActivityScreen(data: widget.data),
    };
    return PopScope(
      canPop: _section == AdminSection.overview,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(AdminSection.overview);
      },
      child: wide
          ? Scaffold(
              backgroundColor: scaffoldCanvasColor(context),
              body: Row(
                children: [
                  NavigationRail(
                    selectedIndex: selectedIndex,
                    onDestinationSelected: (index) => _select(_sections[index]),
                    labelType: NavigationRailLabelType.all,
                    destinations: [
                      for (final section in _sections)
                        switch (section) {
                          AdminSection.overview => NavigationRailDestination(
                            icon: const Icon(Icons.dashboard_outlined),
                            selectedIcon: const Icon(Icons.dashboard),
                            label: Text(labels.adminOverview),
                          ),
                          AdminSection.accounts => NavigationRailDestination(
                            icon: const Icon(Icons.people_outline),
                            selectedIcon: const Icon(Icons.people),
                            label: Text(labels.adminAccounts),
                          ),
                          AdminSection.categories => NavigationRailDestination(
                            icon: const Icon(Icons.category_outlined),
                            selectedIcon: const Icon(Icons.category),
                            label: Text(labels.adminCategories),
                          ),
                          AdminSection.activity => NavigationRailDestination(
                            icon: const Icon(Icons.fact_check_outlined),
                            selectedIcon: const Icon(Icons.fact_check),
                            label: Text(labels.adminActivity),
                          ),
                        },
                    ],
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: palette.cardBorder,
                  ),
                  Expanded(child: body),
                ],
              ),
            )
          : Scaffold(
              backgroundColor: scaffoldCanvasColor(context),
              body: body,
              bottomNavigationBar: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: palette.cardBorder)),
                ),
                child: NavigationBar(
                  selectedIndex: selectedIndex,
                  onDestinationSelected: (index) => _select(_sections[index]),
                  destinations: [
                    for (final section in _sections)
                      switch (section) {
                        AdminSection.overview => NavigationDestination(
                          icon: const Icon(Icons.dashboard_outlined),
                          selectedIcon: const Icon(Icons.dashboard),
                          label: labels.adminOverview,
                        ),
                        AdminSection.accounts => NavigationDestination(
                          icon: const Icon(Icons.people_outline),
                          selectedIcon: const Icon(Icons.people),
                          label: labels.adminAccounts,
                        ),
                        AdminSection.categories => NavigationDestination(
                          icon: const Icon(Icons.category_outlined),
                          selectedIcon: const Icon(Icons.category),
                          label: labels.adminCategories,
                        ),
                        AdminSection.activity => NavigationDestination(
                          icon: const Icon(Icons.fact_check_outlined),
                          selectedIcon: const Icon(Icons.fact_check),
                          label: labels.adminActivity,
                        ),
                      },
                  ],
                ),
              ),
            ),
    );
  }
}

class AdminOverviewScreen extends StatefulWidget {
  const AdminOverviewScreen({
    super.key,
    required this.data,
    required this.onOpen,
    this.ruleEditor,
  });

  final AdminData data;
  final ValueChanged<AdminSection> onOpen;
  final WidgetBuilder? ruleEditor;

  @override
  State<AdminOverviewScreen> createState() => _AdminOverviewScreenState();
}

class _AdminOverviewScreenState extends State<AdminOverviewScreen>
    with LiveRefreshListener {
  AdminOverview? _overview;
  var _loading = true;
  var _failed = false;
  var _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void onLiveRefresh() => unawaited(_load());

  Future<void> _load() async {
    final request = ++_request;
    setState(() => _loading = true);
    try {
      final overview = await widget.data.overview();
      if (!mounted || request != _request) return;
      setState(() {
        _overview = overview;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final overview = _overview;
    final ruleEditor = widget.ruleEditor;
    return Scaffold(
      backgroundColor: scaffoldCanvasColor(context),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(labels.adminOverview),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (_loading) const LinearProgressIndicator(),
              if (_failed) ...[
                Text(labels.adminOverviewUnavailable),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: _load,
                    child: Text(labels.retry),
                  ),
                ),
              ],
              if (overview != null) ...[
                _MetricGroup(
                  children: [
                    _Metric(
                      icon: Icons.people_outline,
                      label: labels.adminAccountsActive,
                      value: labels.adminAccountsOfTotal(
                        overview.usersActive,
                        overview.usersTotal,
                      ),
                      onTap: () => widget.onOpen(AdminSection.accounts),
                    ),
                    _Metric(
                      icon: Icons.hourglass_empty,
                      label: labels.adminAccountsPending,
                      value: '${overview.usersPending}',
                    ),
                    _Metric(
                      icon: Icons.person_off_outlined,
                      label: labels.adminAccountsDeactivated,
                      value: '${overview.usersDeactivated}',
                    ),
                    _Metric(
                      icon: Icons.category_outlined,
                      label: labels.adminCategoriesPublished,
                      value: '${overview.categoriesPublished}',
                      onTap: () => widget.onOpen(AdminSection.categories),
                    ),
                  ],
                ),
                _MetricGroup(
                  children: [
                    _Metric(
                      icon: Icons.event_available_outlined,
                      label: labels.adminDeadlinesConfigured,
                      value: '${overview.deadlinesConfigured}',
                    ),
                    _Metric(
                      icon: Icons.warning_amber_outlined,
                      label: labels.adminDeadlinesUrgent,
                      value: '${overview.deadlinesUrgent}',
                      alert: overview.deadlinesUrgent > 0,
                    ),
                    _Metric(
                      icon: Icons.event_busy_outlined,
                      label: labels.adminDeadlinesExpired,
                      value: '${overview.deadlinesExpired}',
                      alert: overview.deadlinesExpired > 0,
                    ),
                  ],
                ),
                _MetricGroup(
                  children: [
                    _Metric(
                      icon: Icons.mark_email_read_outlined,
                      label: labels.adminRemindersSent,
                      value: '${overview.remindersSent}',
                    ),
                    _Metric(
                      icon: Icons.error_outline,
                      label: labels.adminRemindersFailed,
                      value: '${overview.remindersFailed}',
                      alert: overview.remindersFailed > 0,
                      onTap: () => widget.onOpen(AdminSection.activity),
                    ),
                    _Metric(
                      icon: Icons.help_outline,
                      label: labels.adminRemindersUncertain,
                      value: '${overview.remindersUncertain}',
                      onTap: () => widget.onOpen(AdminSection.activity),
                    ),
                    _Metric(
                      icon: Icons.schedule,
                      label: labels.adminRemindersWaiting,
                      value: '${overview.remindersWaiting}',
                    ),
                    _Metric(
                      icon: Icons.smartphone,
                      label: labels.adminDevices,
                      value: '${overview.devices}',
                    ),
                  ],
                ),
              ],
              if (ruleEditor != null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: Text(labels.adminDefaultRule),
                    subtitle: Text(labels.adminDefaultRuleHint),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        Navigator.of(context)
                            .push(MaterialPageRoute<bool>(builder: ruleEditor)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricGroup extends StatelessWidget {
  const _MetricGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(indent: 68),
          children[i],
        ],
      ],
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.icon,
    required this.label,
    required this.value,
    this.alert = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool alert;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final urgent = DeadlineStatusPalette.of(context).urgent;
    return MergeSemantics(
      child: ListTile(
        leading: WarmIconBadge(
          icon: icon,
          size: 38,
          iconSize: 19,
          foreground: alert ? urgent.foreground : null,
          background: alert ? urgent.background : null,
        ),
        title: Text(label),
        trailing: Text(
          value,
          style: tabularStyle(theme.textTheme.titleMedium).copyWith(
            color: alert ? urgent.foreground : theme.colorScheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        onTap: onTap,
      ),
    );
  }
}

class AdminActivityScreen extends StatelessWidget {
  const AdminActivityScreen({super.key, required this.data});

  final AdminData data;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(labels.adminActivity),
          bottom: TabBar(
            tabs: [
              Tab(text: labels.adminProblems),
              Tab(text: labels.adminAuditLog),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _PagedList<ReminderProblem>(
              load: (last) => data.problems(before: last?.scheduledAt),
              empty: labels.adminNoProblems,
              unavailable: labels.adminProblemsUnavailable,
              item: (context, problem) => _ProblemTile(problem: problem),
            ),
            _PagedList<AuditEntry>(
              load: (last) => data.audit(after: last),
              empty: labels.adminNoAudit,
              unavailable: labels.adminAuditUnavailable,
              item: (context, entry) => _AuditTile(entry: entry),
            ),
          ],
        ),
      ),
    );
  }
}

/// A newest-first list that pages by its last item and reloads on live
/// changes.
class _PagedList<T> extends StatefulWidget {
  const _PagedList({
    super.key,
    required this.load,
    required this.empty,
    required this.unavailable,
    required this.item,
  });

  final Future<List<T>> Function(T? last) load;
  final String empty;
  final String unavailable;
  final Widget Function(BuildContext, T) item;

  @override
  State<_PagedList<T>> createState() => _PagedListState<T>();
}

class _PagedListState<T> extends State<_PagedList<T>>
    with LiveRefreshListener, AutomaticKeepAliveClientMixin {
  var _items = <T>[];
  var _loading = true;
  var _failed = false;
  var _more = false;
  var _request = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void onLiveRefresh() => unawaited(_load());

  Future<void> _load({bool append = false}) async {
    final request = ++_request;
    setState(() => _loading = true);
    try {
      final page = await widget.load(append ? _items.lastOrNull : null);
      if (!mounted || request != _request) return;
      setState(() {
        _items = append ? [..._items, ...page] : page;
        _more = page.length >= SupabaseAdminData.pageSize;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final labels = context.l10n;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_failed) ...[
            Text(widget.unavailable),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(onPressed: _load, child: Text(labels.retry)),
            ),
          ] else if (!_loading && _items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(widget.empty),
            ),
          for (final item in _items) widget.item(context, item),
          if (_more && !_failed)
            Align(
              child: TextButton(
                onPressed: _loading ? null : () => _load(append: true),
                child: Text(labels.adminLoadMore),
              ),
            ),
        ],
      ),
    );
  }
}

String _dateTime(BuildContext context, DateTime value) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  return DateFormat.yMd(locale).add_Hm().format(value.toLocal());
}

class _ProblemTile extends StatelessWidget {
  const _ProblemTile({required this.problem});

  final ReminderProblem problem;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final outcome = problem.outcome;
    return Card(
      child: ListTile(
        leading: Icon(
          Icons.error_outline,
          color: Theme.of(context).colorScheme.error,
        ),
        title: Text(problem.typeName(language)),
        subtitle: Text(
          [
            ?problem.account,
            notificationStateLabel(labels, problem.state),
            _dateTime(context, problem.scheduledAt),
            if (outcome != null) labels.adminProblemReason(outcome),
          ].join('\n'),
        ),
        isThreeLine: true,
      ),
    );
  }
}

String auditActionLabel(AppLocalizations labels, String action) =>
    switch (action) {
      'account_action_started' => labels.auditAccountActionStarted,
      'account_action_completed' => labels.auditAccountActionCompleted,
      'account_name_changed' => labels.auditAccountNameChanged,
      'catalog.assignments_saved' => labels.auditAssignmentsSaved,
      'catalog.instance_saved' => labels.auditInstanceSaved,
      'catalog.item_removed' => labels.auditItemRemoved,
      'catalog.template_saved' => labels.auditTemplateSaved,
      'catalog.type_moved' => labels.auditTypeMoved,
      'catalog.type_saved' => labels.auditTypeSaved,
      'deadline_date_saved' => labels.auditDeadlineDateSaved,
      'deadline_details_saved' => labels.auditDeadlineDetailsSaved,
      'notification.rule_removed' => labels.auditRuleRemoved,
      'notification.rule_saved' => labels.auditRuleSaved,
      'onboarding_completed' => labels.auditOnboardingCompleted,
      'owner_bootstrap' => labels.auditOwnerBootstrap,
      _ => action,
    };

class _AuditTile extends StatelessWidget {
  const _AuditTile({required this.entry});

  final AuditEntry entry;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final changes = entry.changes;
    return Card(
      child: ExpansionTile(
        title: Text(
          [auditActionLabel(labels, entry.action), ?entry.target].join(' · '),
        ),
        subtitle: Text(
          labels.adminAuditBy(
            entry.actor ?? labels.adminSystemActor,
            _dateTime(context, entry.createdAt),
          ),
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
        children: [
          for (final change in changes)
            Text(change, textDirection: TextDirection.ltr),
        ],
      ),
    );
  }
}
