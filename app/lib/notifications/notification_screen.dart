import 'dart:async';

import 'package:flutter/material.dart';

import '../deadlines/deadline_labels.dart';
import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';
import '../sync/live_updates.dart';
import 'notification_models.dart';
import 'notification_repository.dart';
import 'push_registration.dart';

typedef NotificationPageLoader = Future<List<NotificationRecord>> Function({
  String? ownerId,
  DateTime? before,
});

String notificationStateLabel(
  AppLocalizations labels,
  NotificationState state,
) => switch (state) {
  NotificationState.pending ||
  NotificationState.leased => labels.notificationStatePending,
  NotificationState.inFlight => labels.notificationStateSending,
  NotificationState.accepted ||
  NotificationState.delivered => labels.notificationStateAccepted,
  NotificationState.failed => labels.notificationStateFailed,
  NotificationState.cancelled => labels.notificationStateCancelled,
  NotificationState.uncertain => labels.notificationStateUncertain,
  NotificationState.mixed => labels.notificationStateMixed,
};

Icon _stateIcon(BuildContext context, NotificationState state) {
  // Same tones as the deadline status icons, so both screens read alike.
  final dark = Theme.of(context).brightness == Brightness.dark;
  final muted = Theme.of(context).colorScheme.onSurfaceVariant;
  final (icon, color) = switch (state) {
    NotificationState.accepted || NotificationState.delivered => (
      Icons.mark_email_read_outlined,
      dark ? const Color(0xff80d9a8) : const Color(0xff236c45),
    ),
    NotificationState.failed => (
      Icons.error_outline,
      dark ? const Color(0xffffaaa4) : const Color(0xffba1a1a),
    ),
    NotificationState.cancelled => (Icons.block, muted),
    NotificationState.uncertain || NotificationState.mixed => (
      Icons.help_outline,
      dark ? const Color(0xffffbe85) : const Color(0xff9e4807),
    ),
    _ => (Icons.schedule, muted),
  };
  return Icon(icon, color: color);
}

class NotificationHistoryScreen extends StatefulWidget {
  const NotificationHistoryScreen({
    super.key,
    required this.load,
    this.ownerId,
    this.registrar,
    this.refresh,
    this.onOpen,
    this.onClose,
  });

  final NotificationPageLoader load;
  final String? ownerId;
  final PushRegistrar? registrar;

  /// Changes when a new push arrives in the foreground, to reload history.
  final Listenable? refresh;
  final void Function(String deadlineId)? onOpen;
  final VoidCallback? onClose;

  @override
  State<NotificationHistoryScreen> createState() =>
      _NotificationHistoryScreenState();
}

class _NotificationHistoryScreenState extends State<NotificationHistoryScreen>
    with LiveRefreshListener {
  @override
  void onLiveRefresh() => _reload();

  List<NotificationRecord> _records = const [];
  PushPermission? _permission;
  int _request = 0;
  bool _loading = true;
  bool _failed = false;
  bool _more = false;
  bool _enabling = false;

  @override
  void initState() {
    super.initState();
    widget.refresh?.addListener(_reload);
    unawaited(_load());
    unawaited(_readPermission());
  }

  @override
  void didUpdateWidget(NotificationHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) {
      oldWidget.refresh?.removeListener(_reload);
      widget.refresh?.addListener(_reload);
    }
    if (oldWidget.ownerId != widget.ownerId) unawaited(_load());
  }

  @override
  void dispose() {
    widget.refresh?.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _readPermission() async {
    final registrar = widget.registrar;
    if (registrar == null) return;
    try {
      final permission = await registrar.sync();
      if (mounted) setState(() => _permission = permission);
    } catch (_) {
      if (mounted) setState(() => _permission = PushPermission.unsupported);
    }
  }

  Future<void> _enable() async {
    final registrar = widget.registrar;
    if (registrar == null || _enabling) return;
    setState(() => _enabling = true);
    try {
      final permission = await registrar.sync(prompt: true);
      if (mounted) setState(() => _permission = permission);
    } catch (_) {
      if (mounted) setState(() => _permission = PushPermission.unsupported);
    } finally {
      if (mounted) setState(() => _enabling = false);
    }
  }

  Future<void> _load({bool append = false}) async {
    if (append && (_loading || !_more)) return;
    final request = ++_request;
    final before = append ? _records.last.scheduledAt : null;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.load(ownerId: widget.ownerId, before: before);
      if (!mounted || request != _request) return;
      setState(() {
        _records = append ? [..._records, ...page] : page;
        _more = page.length == NotificationRepository.pageSize;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Widget? _pushCard(AppLocalizations labels) {
    final permission = _permission;
    if (widget.registrar == null || permission == null) return null;
    final theme = Theme.of(context);
    if (permission == PushPermission.granted) {
      return Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: ListTile(
          leading: Icon(
            Icons.notifications_active_outlined,
            color: theme.colorScheme.primary,
          ),
          title: Text(labels.notificationsPushOn),
        ),
      );
    }
    final denied = permission == PushPermission.denied;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.notifications_off_outlined,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    labels.notificationsPushOff,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              denied
                  ? labels.notificationsDenied
                  : labels.notificationsPushOffDetail,
              style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
            ),
            if (!denied && permission != PushPermission.unsupported) ...[
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.icon(
                  onPressed: _enabling ? null : _enable,
                  icon: const Icon(Icons.notifications_active_outlined),
                  label: Text(labels.notificationsTurnOn),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _empty(String text, {Widget? action}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
      child: Column(
        children: [
          Icon(
            Icons.notifications_none,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          ?action,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final card = _pushCard(labels);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: widget.onClose == null
            ? null
            : BackButton(onPressed: widget.onClose),
        title: Text(labels.notificationsTitle),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              ?card,
              if (_loading && _records.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_failed && _records.isEmpty)
                _empty(
                  labels.notificationsUnavailable,
                  action: TextButton(
                    onPressed: _load,
                    child: Text(labels.retry),
                  ),
                )
              else if (_records.isEmpty)
                _empty(labels.notificationsEmpty),
              for (final record in _records) _tile(labels, record),
              if (_more)
                Center(
                  child: TextButton(
                    onPressed: _loading ? null : () => _load(append: true),
                    child: Text(labels.notificationsLoadMore),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(AppLocalizations labels, NotificationRecord record) {
    final state = notificationStateLabel(labels, record.state);
    final day = formatDeadlineDate(context, record.localDay);
    final title = record.title;
    final body = record.body;
    // Stored text keeps the language it was sent in; mark its direction.
    final direction = record.locale == 'ar'
        ? TextDirection.rtl
        : record.locale == null
        ? null
        : TextDirection.ltr;
    final theme = Theme.of(context);
    final meta = [
      day,
      state,
      if (record.outdated) labels.notificationsOutdated,
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen == null
            ? null
            : () => widget.onOpen!(record.deadlineId),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _stateIcon(context, record.state),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title ?? day,
                      textDirection: direction,
                      style: theme.textTheme.titleMedium,
                    ),
                    if (body != null) ...[
                      const SizedBox(height: 4),
                      Text(body, textDirection: direction),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      meta,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.onOpen != null)
                Icon(
                  Icons.chevron_right,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
