import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../catalog/catalog_icons.dart';
import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';

enum WhatsNewKind { category, section, feature }

/// Something that appeared since the user last opened "What's new": a new
/// category, a new section inside one of their categories, or a new feature.
class WhatsNewItem {
  const WhatsNewItem({
    required this.kind,
    required this.id,
    this.instanceId,
    this.icon,
    this.hidden = false,
    this.names = const {},
    this.categoryNames = const {},
    this.title = const {},
    this.body = const {},
  });

  static WhatsNewItem? fromJson(Map<String, dynamic> json) {
    final kind = switch (json['kind']) {
      'category' => WhatsNewKind.category,
      'section' => WhatsNewKind.section,
      'feature' => WhatsNewKind.feature,
      _ => null,
    };
    if (kind == null) return null;
    Map<String, String> names(Object? value) => value is Map
        ? {
            for (final entry in value.entries)
              if (entry.value is String) '${entry.key}': entry.value as String,
          }
        : const {};
    return WhatsNewItem(
      kind: kind,
      id: json['id'] as String,
      instanceId: json['instance_id'] as String?,
      icon: json['icon'] as String?,
      hidden: json['hidden'] == true,
      names: names(json['names']),
      categoryNames: names(json['category_names']),
      title: names(json['title']),
      body: names(json['body']),
    );
  }

  final WhatsNewKind kind;
  final String id;
  final String? instanceId;
  final String? icon;
  final bool hidden;
  final Map<String, String> names;
  final Map<String, String> categoryNames;
  final Map<String, String> title;
  final Map<String, String> body;
}

abstract interface class WhatsNewSource {
  Future<List<WhatsNewItem>> load();

  /// Clears the badge for this account on every phone.
  Future<void> markSeen();

  /// Shows a category the user had hidden.
  Future<void> showCategory(String instanceId);
}

class SupabaseWhatsNew implements WhatsNewSource {
  const SupabaseWhatsNew(this._client);

  final SupabaseClient _client;

  @override
  Future<List<WhatsNewItem>> load() async {
    final json = await _client
        .schema('api')
        .rpc<Map<String, dynamic>>('whats_new');
    return [
      for (final row in json['items'] as List<dynamic>? ?? const [])
        ?WhatsNewItem.fromJson(row as Map<String, dynamic>),
    ];
  }

  @override
  Future<void> markSeen() =>
      _client.schema('api').rpc<String>('mark_whats_new_seen');

  @override
  Future<void> showCategory(String instanceId) => _client
      .schema('api')
      .rpc<bool>(
        'set_category_hidden',
        params: {'p_instance_id': instanceId, 'p_hidden': false},
      );
}

/// The bell in the top right of the home screen. A badge counts what is new.
class WhatsNewButton extends StatelessWidget {
  const WhatsNewButton({
    super.key,
    required this.items,
    required this.source,
    this.onChanged,
  });

  final List<WhatsNewItem> items;
  final WhatsNewSource source;

  /// Called after the sheet was opened (the badge is cleared) and after a
  /// hidden category was shown again.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final count = items.length;
    return IconButton(
      key: const ValueKey('whats-new'),
      tooltip: count == 0
          ? labels.whatsNewTitle
          : labels.whatsNewTooltip(count),
      onPressed: () => unawaited(_open(context)),
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text(MaterialLocalizations.of(context).formatDecimal(count)),
        child: Icon(
          count > 0 ? Icons.notifications_active : Icons.notifications_none,
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    final shown = List.of(items);
    if (shown.isNotEmpty) {
      unawaited(
        source.markSeen().then((_) => onChanged?.call(), onError: (_) {}),
      );
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) =>
          _WhatsNewSheet(items: shown, source: source, onShown: onChanged),
    );
  }
}

class _WhatsNewSheet extends StatefulWidget {
  const _WhatsNewSheet({
    required this.items,
    required this.source,
    this.onShown,
  });

  final List<WhatsNewItem> items;
  final WhatsNewSource source;
  final VoidCallback? onShown;

  @override
  State<_WhatsNewSheet> createState() => _WhatsNewSheetState();
}

class _WhatsNewSheetState extends State<_WhatsNewSheet> {
  final _shown = <String>{};
  final _saving = <String>{};

  Future<void> _show(String instanceId) async {
    final labels = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _saving.add(instanceId));
    try {
      await widget.source.showCategory(instanceId);
      if (!mounted) return;
      setState(() => _shown.add(instanceId));
      widget.onShown?.call();
    } catch (_) {
      messenger
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(labels.catalogHideFailed)));
    } finally {
      if (mounted) setState(() => _saving.remove(instanceId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    String text(Map<String, String> values) =>
        values[language] ?? values['en'] ?? labels.catalogNameUnavailable;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Semantics(
              header: true,
              child: Text(
                labels.whatsNewTitle,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            if (widget.items.isEmpty) Text(labels.whatsNewEmpty),
            for (final item in widget.items)
              Card(
                key: ValueKey('news:${item.kind.name}:${item.id}'),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        leading: Icon(
                          item.kind == WhatsNewKind.feature
                              ? Icons.auto_awesome_outlined
                              : catalogIcon(item.icon),
                        ),
                        title: Text(
                          item.kind == WhatsNewKind.feature
                              ? text(item.title)
                              : text(item.names),
                        ),
                        subtitle: Text(switch (item.kind) {
                          WhatsNewKind.feature =>
                            '${labels.whatsNewFeature}\n${text(item.body)}',
                          WhatsNewKind.category => labels.whatsNewCategory,
                          WhatsNewKind.section => labels.whatsNewSection(
                            text(item.categoryNames),
                          ),
                        }),
                      ),
                      if (item.hidden && item.instanceId != null)
                        _hiddenRow(item.instanceId!, labels),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _hiddenRow(String instanceId, AppLocalizations labels) {
    if (_shown.contains(instanceId)) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, bottom: 8),
        child: Text(labels.whatsNewNowShown),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(labels.whatsNewHiddenNote),
          FilledButton.tonal(
            onPressed: _saving.contains(instanceId)
                ? null
                : () => unawaited(_show(instanceId)),
            child: Text(labels.whatsNewShow),
          ),
        ],
      ),
    );
  }
}
