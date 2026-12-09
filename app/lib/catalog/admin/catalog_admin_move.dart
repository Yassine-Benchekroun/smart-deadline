import 'package:flutter/material.dart';

import 'catalog_admin_data.dart';
import 'catalog_admin_text.dart';
import 'catalog_admin_widgets.dart';

class CatalogMovePage extends StatelessWidget {
  const CatalogMovePage({
    super.key,
    required this.data,
    required this.item,
    required this.parent,
  });

  final CatalogAdminData data;
  final ManagedCatalogItem item;
  final ManagedCatalogItem parent;

  Future<
    ({
      List<ManagedCatalogItem> destinations,
      List<ManagedCatalogItem> sources,
      Map<String, String> names,
    })
  >
  _load() async {
    final items = await Future.wait([
      data.items(ManagedCatalogKind.template),
      data.moveSources(item.id),
    ]);
    final sources = items[1];
    return (
      destinations: items[0]
          .where((category) => category.id != parent.id)
          .toList(),
      sources: sources,
      names: await data.ownerNames(sources.map((source) => source.ownerId!)),
    );
  }

  @override
  Widget build(BuildContext context) => CatalogPageData(
    title: CatalogText.move.of(context),
    load: _load,
    refreshable: false,
    body: (context, result, _) => _MoveTypeForm(
      data: data,
      item: item,
      parent: parent,
      destinations: result.destinations,
      sources: result.sources,
      ownerNames: result.names,
    ),
  );
}

class _MoveTypeForm extends StatefulWidget {
  const _MoveTypeForm({
    required this.data,
    required this.item,
    required this.parent,
    required this.destinations,
    required this.sources,
    required this.ownerNames,
  });

  final CatalogAdminData data;
  final ManagedCatalogItem item;
  final ManagedCatalogItem parent;
  final List<ManagedCatalogItem> destinations;
  final List<ManagedCatalogItem> sources;
  final Map<String, String> ownerNames;

  @override
  State<_MoveTypeForm> createState() => _MoveTypeFormState();
}

class _MoveTypeFormState extends State<_MoveTypeForm> {
  final _mapping = <String, String>{};
  ManagedCatalogItem? _destination;
  Future<List<ManagedCatalogItem>>? _instances;
  bool _busy = false;
  Object? _error;

  void _chooseDestination(String? id) {
    if (id == null) return;
    final destination = widget.destinations.singleWhere(
      (value) => value.id == id,
    );
    setState(() {
      _destination = destination;
      _mapping.clear();
      _error = null;
      _instances = widget.data.items(
        ManagedCatalogKind.instance,
        filters: {'template_id': id},
        batchColumn: 'user_id',
        batchIds: widget.sources.map((source) => source.ownerId!).toSet(),
      );
    });
  }

  Future<void> _preview() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final destination = _destination!.id;
      final mapping = Map<String, String>.of(_mapping);
      final count = await widget.data.moveType(
        typeId: widget.item.id,
        templateId: destination,
        instanceMap: mapping,
        preview: true,
      );
      if (!mounted) return;
      final approved = await confirmCatalogChange(
        context,
        action: CatalogText.move,
        message: catalogCount(context, count, accounts: false),
      );
      if (!approved || !mounted) return;
      await widget.data.moveType(
        typeId: widget.item.id,
        templateId: destination,
        instanceMap: mapping,
        preview: false,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _instanceName(
    BuildContext context,
    ManagedCatalogItem item,
    ManagedCatalogItem parent,
  ) => '${item.title(context, parent: parent)} · ${item.id.split('-').first}';

  Widget _mappingRow(
    BuildContext context,
    ManagedCatalogItem source,
    List<ManagedCatalogItem> destinations,
  ) {
    final eligible = destinations.where((target) {
      return target.ownerId == source.ownerId &&
          (!_mapping.containsValue(target.id) ||
              _mapping[source.id] == target.id);
    });
    final sourceName = _instanceName(context, source, widget.parent);
    final owner = widget.ownerNames[source.ownerId] ?? source.ownerId!;
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(sourceName, style: Theme.of(context).textTheme.titleSmall),
          Text(owner),
          if (eligible.isEmpty)
            Text(CatalogText.missingDestination.of(context))
          else
            DropdownButtonFormField<String>(
              key: ValueKey('${_destination!.id}/${source.id}'),
              initialValue: _mapping[source.id],
              isExpanded: true,
              decoration: InputDecoration(
                labelText: CatalogText.destinationInstance.of(context),
              ),
              items: [
                for (final item in eligible)
                  DropdownMenuItem(
                    value: item.id,
                    child: Text(
                      _instanceName(context, item, _destination!),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (id) {
                      if (id != null) setState(() => _mapping[source.id] = id);
                    },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_busy) const LinearProgressIndicator(),
        Text(
          widget.item.title(context),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (widget.destinations.isEmpty)
          Text(CatalogText.noDestinations.of(context))
        else
          DropdownButtonFormField<String>(
            initialValue: _destination?.id,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: CatalogText.targetCategory.of(context),
            ),
            items: [
              for (final destination in widget.destinations)
                DropdownMenuItem(
                  value: destination.id,
                  child: Text(
                    destination.title(context),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _busy ? null : _chooseDestination,
          ),
        if (_instances != null)
          FutureBuilder<List<ManagedCatalogItem>>(
            future: _instances,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (snapshot.hasError) {
                return CatalogActionError(error: snapshot.error!);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final source in widget.sources)
                    _mappingRow(context, source, snapshot.data!),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy || _mapping.length != widget.sources.length
                        ? null
                        : _preview,
                    child: Text(CatalogText.preview.of(context)),
                  ),
                ],
              );
            },
          ),
        if (_error case final error?) CatalogActionError(error: error),
      ],
    ),
  );
}
