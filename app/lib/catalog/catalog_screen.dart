import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_repository.dart';
import '../l10n/app_localizations.dart';
import '../sync/live_updates.dart';
import 'admin/catalog_admin_data.dart';
import 'admin/catalog_admin_screen.dart';
import 'catalog_icons.dart';
import 'catalog_repository.dart';

class CatalogScreen extends StatelessWidget {
  const CatalogScreen({
    super.key,
    required this.client,
    required this.identity,
    required this.onClose,
  });

  final SupabaseClient client;
  final AccountIdentity identity;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => switch (identity.role) {
    AccountRole.admin => CatalogAdminScreen(
      key: ValueKey(identity.userId),
      data: CatalogAdminData(client),
      onClose: onClose,
    ),
    AccountRole.user => RegularCatalogScreen(
      key: ValueKey(identity.userId),
      loadCatalog: CatalogRepository(client).load,
      setHidden: CatalogRepository(client).setHidden,
      onClose: onClose,
    ),
  };
}

class RegularCatalogScreen extends StatefulWidget {
  const RegularCatalogScreen({
    super.key,
    required this.loadCatalog,
    required this.onClose,
    this.setHidden,
  });

  final Future<List<CatalogInstance>> Function() loadCatalog;
  final VoidCallback onClose;

  /// Saves a show/hide choice; without it the switches are not shown.
  final Future<void> Function(String instanceId, bool hidden)? setHidden;

  @override
  State<RegularCatalogScreen> createState() => _RegularCatalogScreenState();
}

class _RegularCatalogScreenState extends State<RegularCatalogScreen>
    with WidgetsBindingObserver, LiveRefreshListener {
  late Future<List<CatalogInstance>> _catalog;

  /// Choices made on this screen, shown before the next reload confirms them.
  final _hidden = <String, bool>{};
  final _saving = <String>{};

  Future<void> _setHidden(CatalogInstance instance, bool hidden) async {
    final save = widget.setHidden;
    if (save == null || _saving.contains(instance.id)) return;
    final labels = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _hidden[instance.id] = hidden;
      _saving.add(instance.id);
    });
    try {
      await save(instance.id, hidden);
    } catch (_) {
      if (!mounted) return;
      setState(() => _hidden[instance.id] = instance.hidden);
      messenger
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(labels.catalogHideFailed)));
    } finally {
      if (mounted) setState(() => _saving.remove(instance.id));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _catalog = widget.loadCatalog();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void onLiveRefresh() => _refresh();

  Future<void> _refresh() async {
    final pending = widget.loadCatalog();
    setState(() {
      _catalog = pending;
    });
    try {
      await pending;
      // The server copy now has every saved choice.
      if (mounted) {
        setState(() => _hidden.removeWhere((id, _) => !_saving.contains(id)));
      }
    } catch (_) {
      // FutureBuilder shows the localized error and hides the previous snapshot.
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: widget.onClose),
        title: Text(labels.catalogTitle),
      ),
      body: SafeArea(
        child: FutureBuilder<List<CatalogInstance>>(
          future: _catalog,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final instances = snapshot.data;
            if (instances == null || instances.isEmpty) {
              return RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(24),
                  children: [
                    Text(
                      instances == null
                          ? labels.catalogUnavailable
                          : labels.catalogEmpty,
                    ),
                    if (instances == null)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: _refresh,
                          child: Text(labels.retry),
                        ),
                      ),
                  ],
                ),
              );
            }
            final canHide = widget.setHidden != null;
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                itemCount: instances.length + (canHide ? 1 : 0),
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (canHide && index == 0) {
                    return Text(labels.catalogHideHint);
                  }
                  final instance = instances[index - (canHide ? 1 : 0)];
                  final hidden = _hidden[instance.id] ?? instance.hidden;
                  return _InstanceCard(
                    key: ValueKey(instance.id),
                    instance: instance,
                    unavailableName: labels.catalogNameUnavailable,
                    hidden: hidden,
                    canHide: canHide,
                    onShownChanged: !canHide || _saving.contains(instance.id)
                        ? null
                        : (shown) => _setHidden(instance, !shown),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class _InstanceCard extends StatelessWidget {
  const _InstanceCard({
    super.key,
    required this.instance,
    required this.unavailableName,
    this.hidden = false,
    this.canHide = false,
    this.onShownChanged,
  });

  final CatalogInstance instance;
  final String unavailableName;
  final bool hidden;
  final bool canHide;
  final ValueChanged<bool>? onShownChanged;

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    String localName(Map<String, String> names) {
      final name = names[language]?.trim();
      return name == null || name.isEmpty ? unavailableName : name;
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: ListTile(
                leading: Icon(catalogIcon(instance.icon)),
                title: Text(
                  localName(instance.names),
                  style: theme.textTheme.titleLarge,
                ),
                subtitle: switch (instance.categoryNames[language]?.trim()) {
                  final category?
                      when instance.customName &&
                          category.isNotEmpty &&
                          category != localName(instance.names) =>
                    Text(category),
                  _ => null,
                },
              ),
            ),
            if (canHide)
              SwitchListTile(
                key: ValueKey('show:${instance.id}'),
                title: Text(AppLocalizations.of(context).catalogShowOnHome),
                value: !hidden,
                onChanged: onShownChanged,
              ),
            for (final type in instance.types)
              Card(
                key: ValueKey(type.deadlineId),
                elevation: 0,
                color: theme.colorScheme.surfaceContainerHigh,
                child: ListTile(
                  leading: Icon(catalogIcon(type.icon)),
                  title: Text(localName(type.names)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
