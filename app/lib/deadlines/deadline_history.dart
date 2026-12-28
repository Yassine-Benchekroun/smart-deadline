import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../sync/live_updates.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_settings.dart';
import '../theme/warm_widgets.dart';
import 'deadline_labels.dart';
import 'deadline_models.dart';
import 'deadline_repository.dart';

class DeadlineHistoryScreen extends StatefulWidget {
  const DeadlineHistoryScreen({
    super.key,
    required this.repository,
    this.ownerId,
    this.deadlineId,
    this.deadlines = const {},
    this.categoryLabels = const {},
    this.onClose,
  });

  final DeadlineRepository repository;
  final String? ownerId;
  final String? deadlineId;
  final Map<String, DashboardDeadline> deadlines;

  /// The copy a deadline belongs to ("Clio") when its category has several.
  final Map<String, String> categoryLabels;
  final VoidCallback? onClose;

  @override
  State<DeadlineHistoryScreen> createState() => _DeadlineHistoryScreenState();
}

class _DeadlineHistoryScreenState extends State<DeadlineHistoryScreen>
    with LiveRefreshListener {
  @override
  void onLiveRefresh() => _load();

  List<RenewalRecord> _records = const [];
  int _request = 0;
  bool _loading = true;
  bool _failed = false;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DeadlineHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ownerId != oldWidget.ownerId ||
        widget.deadlineId != oldWidget.deadlineId) {
      _load();
    }
  }

  Future<void> _load({bool append = false}) async {
    if (append && (_loading || !_more)) return;
    final request = ++_request;
    final after = append ? _records.last : null;
    setState(() {
      if (!append) _records = const [];
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.repository.loadHistory(
        ownerId: widget.ownerId,
        deadlineId: widget.deadlineId,
        after: after,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _records = append ? [..._records, ...page] : page;
        _more = page.length == DeadlineRepository.historyPageSize;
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

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    return Scaffold(
      backgroundColor: scaffoldCanvasColor(context),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: widget.onClose == null
            ? null
            : BackButton(onPressed: widget.onClose),
        title: WarmAppBarTitle(DeadlineDetailLabel.history.of(context)),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                itemCount: _records.length + 1,
                itemBuilder: (context, index) {
                  if (index == _records.length) return _footer(context);
                  final record = _records[index];
                  return _HistoryCard(
                    key: ValueKey(record.id),
                    record: record,
                    title: [
                      widget.deadlines[record.deadlineId]?.nameFor(language) ??
                          DeadlineDetailLabel.savedDeadline.of(context),
                      ?widget.categoryLabels[record.deadlineId],
                    ].join(' · '),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_failed) {
      return WarmEmptyCard(
        icon: Icons.cloud_off_outlined,
        message: DeadlineDetailLabel.historyUnavailable.of(context),
        action: TextButton(
          onPressed: () => _load(append: _records.isNotEmpty),
          child: Text(context.l10n.retry),
        ),
      );
    }
    if (_records.isEmpty) {
      return WarmEmptyCard(
        icon: Icons.history,
        message: DeadlineDetailLabel.historyEmpty.of(context),
      );
    }
    if (_more) {
      return Center(
        child: TextButton(
          onPressed: () => _load(append: true),
          child: Text(DeadlineDetailLabel.loadMore.of(context)),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({super.key, required this.record, required this.title});

  final RenewalRecord record;
  final String title;

  @override
  Widget build(BuildContext context) {
    final material = MaterialLocalizations.of(context);
    final acceptedAt = record.acceptedAt.toUtc();
    final recordedTime = material.formatTimeOfDay(
      TimeOfDay.fromDateTime(acceptedAt),
    );
    final actor = record.actorId;
    final actorLabel = actor == null
        ? DeadlineDetailLabel.unavailableActor.of(context)
        : actor == record.userId
        ? DeadlineDetailLabel.accountOwner.of(context)
        : context.l10n.administrator;
    final oldRevision = material.formatDecimal(record.oldRevision);
    final newRevision = material.formatDecimal(record.newRevision);

    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                WarmIconBadge(
                  icon: Icons.history,
                  size: 38,
                  iconSize: 19,
                  foreground: theme.colorScheme.primary,
                  background: theme.colorScheme.primaryContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: theme.textTheme.titleMedium),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            WarmInsetPanel(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _pair(
                    context,
                    DeadlineDetailLabel.previousDates,
                    record.oldStartDate,
                    record.oldEndDate,
                  ),
                  const Divider(height: 16),
                  _pair(
                    context,
                    DeadlineDetailLabel.newDates,
                    record.newStartDate,
                    record.newEndDate,
                    bottomPadding: 0,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 18,
              runSpacing: 4,
              children: [
                _value(
                  context,
                  DeadlineDetailLabel.revision,
                  '\u2066$oldRevision → $newRevision\u2069',
                ),
                _value(context, DeadlineDetailLabel.renewedBy, actorLabel),
                _value(
                  context,
                  DeadlineDetailLabel.recordedAtUtc,
                  '\u2066${formatDeadlineDate(context, acceptedAt)} · $recordedTime\u2069',
                ),
                if (record.amountMad case final amount?)
                  _value(
                    context,
                    DeadlineDetailLabel.amount,
                    formatDeadlineAmount(context, amount),
                  ),
              ],
            ),
            if (record.notes case final notes? when notes.isNotEmpty)
              _value(context, DeadlineDetailLabel.notes, notes),
          ],
        ),
      ),
    );
  }

  Widget _pair(
    BuildContext context,
    DeadlineDetailLabel label,
    DateTime start,
    DateTime end, {
    double bottomPadding = 4,
  }) => _value(
    context,
    label,
    '\u2066${formatDeadlineDate(context, start)} – ${formatDeadlineDate(context, end)}\u2069',
    bottomPadding: bottomPadding,
  );

  Widget _value(
    BuildContext context,
    DeadlineDetailLabel label,
    String value, {
    double bottomPadding = 8,
  }) => Padding(
    padding: EdgeInsets.only(bottom: bottomPadding),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label.of(context), style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 2),
        Text(
          value,
          style: tabularStyle(Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    ),
  );
}
