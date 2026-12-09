import 'package:flutter/material.dart';

import 'catalog_admin_data.dart';
import 'catalog_admin_text.dart';
import 'catalog_admin_widgets.dart';

class CatalogAssignmentsPage extends StatefulWidget {
  const CatalogAssignmentsPage({
    super.key,
    required this.data,
    required this.template,
    required this.assignments,
  });

  final CatalogAdminData data;
  final ManagedCatalogItem template;
  final List<CatalogAssignment> assignments;

  @override
  State<CatalogAssignmentsPage> createState() => _CatalogAssignmentsPageState();
}

class _CatalogAssignmentsPageState extends State<CatalogAssignmentsPage> {
  final _search = TextEditingController();
  final _selected = <String, CatalogAccount>{};
  late final _assigned = {
    for (final assignment in widget.assignments)
      if (assignment.active) assignment.ownerId,
  };
  late Future<List<CatalogAccount>> _accounts = widget.data.searchAccounts('');
  bool _active = true;
  bool _all = false;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _find() => setState(() {
    _accounts = widget.data.searchAccounts(_search.text.trim());
  });

  Future<void> _preview() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ids = await widget.data.changeAssignments(
        templateId: widget.template.id,
        ownerIds: _all ? const [] : _selected.keys,
        active: _active,
        preview: true,
        all: _all,
      );
      if (ids.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(catalogCount(context, 0, accounts: true))),
          );
        }
        return;
      }
      final names = await widget.data.ownerNames(
        ids.where((id) => !_selected.containsKey(id)),
      );
      if (!mounted) return;
      final approved = await confirmCatalogChange(
        context,
        action: _active ? CatalogText.assign : CatalogText.revoke,
        message: catalogCount(context, ids.length, accounts: true),
        details: SizedBox(
          width: 320,
          height: ids.length == 1 ? 64 : 144,
          child: ListView.builder(
            itemCount: ids.length,
            itemBuilder: (context, index) {
              final id = ids[index];
              return Padding(
                padding: const EdgeInsetsDirectional.only(top: 8),
                child: Text(_selected[id]?.label ?? names[id] ?? id),
              );
            },
          ),
        ),
      );
      if (!approved || !mounted) return;
      await widget.data.changeAssignments(
        templateId: widget.template.id,
        ownerIds: ids,
        active: _active,
        preview: false,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text(CatalogText.manageAssignments.of(context))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          Text(
            widget.template.title(context),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          DropdownButtonFormField<bool>(
            initialValue: _active,
            items: [
              DropdownMenuItem(
                value: true,
                child: Text(CatalogText.assign.of(context)),
              ),
              DropdownMenuItem(
                value: false,
                child: Text(CatalogText.revoke.of(context)),
              ),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _active = value!;
                    _selected.clear();
                    _error = null;
                  }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(CatalogText.allEligibleAccounts.of(context)),
            value: _all,
            onChanged: _busy ? null : (value) => setState(() => _all = value),
          ),
          if (!_all) ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    enabled: !_busy,
                    maxLength: 254,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      labelText: CatalogText.findAccounts.of(context),
                      counterText: '',
                    ),
                    onSubmitted: (_) => _find(),
                  ),
                ),
                IconButton(
                  tooltip: CatalogText.findAccounts.of(context),
                  onPressed: _busy ? null : _find,
                  icon: const Icon(Icons.search),
                ),
              ],
            ),
            if (_selected.isNotEmpty) ...[
              Text(CatalogText.selectedAccounts.of(context)),
              for (final account in _selected.values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(account.label),
                  trailing: IconButton(
                    tooltip: CatalogText.clearSelection.of(context),
                    icon: const Icon(Icons.close),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _selected.remove(account.id)),
                  ),
                ),
            ],
            FutureBuilder<List<CatalogAccount>>(
              future: _accounts,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  return CatalogActionError(error: snapshot.error!);
                }
                final eligible = snapshot.data!.where(
                  (account) =>
                      _active ? account.active : _assigned.contains(account.id),
                );
                if (eligible.isEmpty) {
                  return Text(CatalogText.noMatchingAccounts.of(context));
                }
                return Column(
                  children: [
                    for (final account in eligible)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(account.label),
                        subtitle: account.name != null && account.email != null
                            ? Text(
                                account.email!,
                                textDirection: TextDirection.ltr,
                              )
                            : null,
                        value: _selected.containsKey(account.id),
                        onChanged: _busy
                            ? null
                            : (checked) => setState(() {
                                if (checked == true) {
                                  _selected[account.id] = account;
                                } else {
                                  _selected.remove(account.id);
                                }
                              }),
                      ),
                  ],
                );
              },
            ),
          ],
          if (_error case final error?) CatalogActionError(error: error),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy || (!_all && _selected.isEmpty) ? null : _preview,
            child: Text(CatalogText.preview.of(context)),
          ),
        ],
      ),
    ),
  );
}
