import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/l10n.dart';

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
    final scheme = Theme.of(context).colorScheme;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final time = DateFormat.Hm(locale).format(loadedAt.toLocal());
    return Card(
      color: scheme.secondaryContainer,
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: Icon(
          Icons.cloud_off_outlined,
          color: scheme.onSecondaryContainer,
        ),
        title: Text(labels.syncOffline),
        subtitle: Text(labels.syncLastUpdated(time)),
        trailing: TextButton(onPressed: onRetry, child: Text(labels.retry)),
      ),
    );
  }
}
