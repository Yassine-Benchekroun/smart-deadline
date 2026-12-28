import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/warm_widgets.dart';

/// True when a failed read means the server refused access, so cached data
/// must be discarded. Other failures (network, timeouts) keep a stale copy.
bool isAccessDenial(Object error) =>
    error is PostgrestException || error is AuthException;

/// Says honestly that the screen shows the last data the server returned.
class StaleBanner extends StatelessWidget {
  const StaleBanner({super.key, required this.loadedAt, required this.onRetry});

  final DateTime loadedAt;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final theme = Theme.of(context);
    final tone = DeadlineStatusPalette.of(context).upcoming;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final time = DateFormat.Hm(locale).format(loadedAt.toLocal());
    return Card(
      color: tone.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SmartDeadlineTheme.cardRadius),
        side: BorderSide(color: tone.border),
      ),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: WarmIconBadge(
          icon: Icons.cloud_off_outlined,
          foreground: tone.foreground,
          background: theme.colorScheme.surfaceContainerLowest,
        ),
        title: Text(
          labels.syncOffline,
          style: theme.textTheme.titleSmall?.copyWith(color: tone.foreground),
        ),
        subtitle: Text(
          labels.syncLastUpdated(time),
          style: tabularStyle(theme.textTheme.bodySmall)
              .copyWith(color: tone.foreground),
        ),
        trailing: TextButton(onPressed: onRetry, child: Text(labels.retry)),
      ),
    );
  }
}
