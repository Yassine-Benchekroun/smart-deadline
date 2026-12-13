import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import 'app_update.dart';

/// Unread releases use this highlight in the updates panel.
Color unreadHighlight(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0x66FFC107)
    : const Color(0xFFFFECB3);

/// The "App updates" entry in Settings. Hidden when updates are off.
class UpdatesTile extends StatelessWidget {
  const UpdatesTile({super.key});

  @override
  Widget build(BuildContext context) {
    final updater = UpdateScope.maybeOf(context);
    if (updater == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final text = context.l10n;
        final unread = updater.unreadCount;
        final installed = updater.installedBuild;
        return ListTile(
          key: const ValueKey('updates-tile'),
          leading: const Icon(Icons.new_releases_outlined),
          title: Text(text.updatesTitle),
          subtitle: installed == null
              ? null
              : Text(text.updatesInstalledVersion(installed)),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (unread > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFC107),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    text.updatesUnreadCount(unread),
                    style: const TextStyle(
                      color: Colors.black87,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => UpdatesPage(updater: updater),
            ),
          ),
        );
      },
    );
  }
}

/// Lists every published version with its notes. Versions not opened yet on
/// this phone are highlighted in yellow; opened ones are dimmed.
class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key, required this.updater});

  final AppUpdater updater;

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  @override
  void initState() {
    super.initState();
    widget.updater.check();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final updater = widget.updater;
    return Scaffold(
      appBar: AppBar(title: Text(text.updatesTitle)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: updater,
          builder: (context, _) {
            final releases = updater.releases;
            final status = switch (updater.status) {
              _ when updater.hasUpdate => text.updatesAvailableHint,
              UpdateStatus.checking => text.updateChecking,
              UpdateStatus.failed => text.updatesLoadFailed,
              _ => text.updateUpToDate,
            };
            return RefreshIndicator(
              onRefresh: () => updater.check(force: true),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (releases.isEmpty &&
                      updater.status != UpdateStatus.checking &&
                      updater.status != UpdateStatus.failed)
                    Text(text.updatesEmpty),
                  for (final release in releases)
                    _ReleaseCard(
                      release: release,
                      unread: updater.isUnread(release),
                      installed: release.buildNumber == updater.installedBuild,
                      onTap: () {
                        updater.markRead(release);
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ReleaseNotesPage(release: release),
                          ),
                        );
                      },
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

String _date(BuildContext context, DateTime? date) => date == null
    ? ''
    : DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
          .format(date);

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({
    required this.release,
    required this.unread,
    required this.installed,
    required this.onTap,
  });

  final AppRelease release;
  final bool unread;
  final bool installed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final theme = Theme.of(context);
    final details = [
      text.updatesBuild(release.buildNumber),
      if (release.publishedAt != null) _date(context, release.publishedAt),
      if (installed) text.updatesInstalled,
    ].join(' · ');
    final card = Card(
      key: ValueKey('release-${release.buildNumber}'),
      color: unread ? unreadHighlight(context) : null,
      elevation: unread ? 2 : 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: unread ? const Color(0xFFFFC107) : theme.dividerColor,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(
          unread ? Icons.new_releases : Icons.check_circle_outline,
          color: unread ? const Color(0xFFB26A00) : null,
        ),
        title: Text(
          release.name,
          style: unread ? const TextStyle(fontWeight: FontWeight.w600) : null,
        ),
        subtitle: Text(details),
        trailing: unread
            ? Text(
                text.updatesNew,
                style: const TextStyle(
                  color: Color(0xFFB26A00),
                  fontWeight: FontWeight.w700,
                ),
              )
            : const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
    return Semantics(
      label: unread ? text.updatesNew : null,
      child: unread ? card : Opacity(opacity: 0.6, child: card),
    );
  }
}

/// The full description of one version: new features and fixed bugs.
class ReleaseNotesPage extends StatelessWidget {
  const ReleaseNotesPage({super.key, required this.release});

  final AppRelease release;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final theme = Theme.of(context);
    final lines = release.notes.split('\n');
    return Scaffold(
      appBar: AppBar(title: Text(release.name)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
          children: [
            Text(
              [
                text.updatesBuild(release.buildNumber),
                if (release.publishedAt != null)
                  _date(context, release.publishedAt),
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            if (release.notes.isEmpty) Text(text.updatesNoNotes),
            for (final line in lines) _NotesLine(line.trimRight()),
          ],
        ),
      ),
    );
  }
}

/// Shows release notes written as simple Markdown: `#` headings and `-` or
/// `*` bullets. Other text is shown as written.
class _NotesLine extends StatelessWidget {
  const _NotesLine(this.line);

  final String line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trimmed = line.trimLeft();
    if (trimmed.isEmpty) return const SizedBox(height: 8);
    final heading = RegExp(r'^#{1,6}\s+(.*)$').firstMatch(trimmed);
    if (heading != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: Semantics(
          header: true,
          child: Text(
            heading.group(1)!.replaceAll('**', ''),
            style: theme.textTheme.titleMedium,
          ),
        ),
      );
    }
    final bullet = RegExp(r'^[-*•]\s+(.*)$').firstMatch(trimmed);
    if (bullet != null) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: 8, bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('•  '),
            Expanded(child: Text(bullet.group(1)!.replaceAll('**', ''))),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(trimmed.replaceAll('**', '')),
    );
  }
}
