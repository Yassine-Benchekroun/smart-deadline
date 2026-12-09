import 'dart:async';

import 'package:flutter/material.dart';

import '../catalog_icons.dart';
import 'catalog_admin_assignments.dart';
import 'catalog_admin_data.dart';
import 'catalog_admin_forms.dart';
import 'catalog_admin_move.dart';
import 'catalog_admin_text.dart';
import 'catalog_admin_widgets.dart';

class CatalogAdminScreen extends StatefulWidget {
  const CatalogAdminScreen({
    super.key,
    required this.data,
    required this.onClose,
  });

  final CatalogAdminData data;
  final VoidCallback onClose;

  @override
  State<CatalogAdminScreen> createState() => _CatalogAdminScreenState();
}

class _CatalogAdminScreenState extends State<CatalogAdminScreen> {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (didPop) return;
      final navigator = _navigator.currentState;
      if (navigator?.canPop() ?? false) {
        navigator!.maybePop(result);
      } else {
        widget.onClose();
      }
    },
    child: Navigator(
      key: _navigator,
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (context) =>
            _CategoryList(data: widget.data, onClose: widget.onClose),
      ),
    ),
  );
}

class _CategoryList extends StatelessWidget {
  const _CategoryList({required this.data, required this.onClose});

  final CatalogAdminData data;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) =>
      CatalogPageData<List<ManagedCatalogItem>>(
        title: CatalogText.categories.of(context),
        load: () => data.items(ManagedCatalogKind.template),
        onBack: onClose,
        body: (context, categories, reload) => ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: categories.isEmpty ? 2 : categories.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.icon(
                  onPressed: () => _edit(
                    context,
                    reload,
                    CatalogItemForm(
                      data: data,
                      kind: ManagedCatalogKind.template,
                      nextOrder: _nextOrder(categories),
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: Text(CatalogText.newCategory.of(context)),
                ),
              );
            }
            if (categories.isEmpty) {
              return Padding(
                padding: const EdgeInsetsDirectional.only(top: 16),
                child: Text(CatalogText.emptyCategories.of(context)),
              );
            }
            final category = categories[index - 1];
            return Card(
              child: ListTile(
                leading: Icon(catalogIcon(category.icon)),
                title: Text(category.title(context)),
                subtitle: Text(category.statusLabel(context)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await openCatalogForm(
                    context,
                    _CategoryDetail(data: data, id: category.id),
                  );
                  if (context.mounted) reload();
                },
              ),
            );
          },
        ),
      );
}

class _CategoryDetail extends StatelessWidget {
  const _CategoryDetail({required this.data, required this.id});

  final CatalogAdminData data;
  final String id;

  Future<
    ({
      ManagedCatalogItem? template,
      List<ManagedCatalogItem> types,
      List<CatalogAssignment> assignments,
    })
  >
  _load() async {
    final (templates, types, users) = await (
      data.items(ManagedCatalogKind.template, filters: {'id': id}),
      data.items(ManagedCatalogKind.type, filters: {'template_id': id}),
      data.assignments(id),
    ).wait;
    return (template: templates.singleOrNull, types: types, assignments: users);
  }

  @override
  Widget build(BuildContext context) => CatalogPageData(
    title: CatalogText.categories.of(context),
    load: _load,
    body: (context, snapshot, reload) {
      final template = snapshot.template;
      if (template == null) {
        return Center(child: Text(CatalogText.unavailable.of(context)));
      }
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    template.title(context),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text(template.statusLabel(context)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton(
                        onPressed: () => _edit(
                          context,
                          reload,
                          CatalogItemForm(
                            data: data,
                            kind: template.kind,
                            item: template,
                          ),
                        ),
                        child: Text(CatalogText.edit.of(context)),
                      ),
                      OutlinedButton(
                        onPressed: () => _edit(
                          context,
                          reload,
                          CatalogRulePage(data: data, item: template),
                        ),
                        child: Text(CatalogText.overrideRule.of(context)),
                      ),
                    ],
                  ),
                  _SectionHeading(
                    label: CatalogText.types,
                    action: CatalogText.newType,
                    onPressed: () => _edit(
                      context,
                      reload,
                      CatalogItemForm(
                        data: data,
                        kind: ManagedCatalogKind.type,
                        parent: template,
                        nextOrder: _nextOrder(snapshot.types),
                      ),
                    ),
                  ),
                  if (snapshot.types.isEmpty)
                    Text(CatalogText.emptyTypes.of(context)),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.builder(
              itemCount: snapshot.types.length,
              itemBuilder: (context, index) {
                final item = snapshot.types[index];
                final actions = <CatalogText, Widget>{
                  CatalogText.edit: CatalogItemForm(
                    data: data,
                    kind: item.kind,
                    item: item,
                    parent: template,
                  ),
                  CatalogText.move: CatalogMovePage(
                    data: data,
                    item: item,
                    parent: template,
                  ),
                  CatalogText.overrideRule: CatalogRulePage(
                    data: data,
                    item: item,
                  ),
                };
                return ListTile(
                  leading: Icon(catalogIcon(item.icon)),
                  title: Text(item.title(context)),
                  subtitle: Text(item.statusLabel(context)),
                  onTap: () =>
                      _edit(context, reload, actions[CatalogText.edit]!),
                  trailing: PopupMenuButton<CatalogText>(
                    onSelected: (action) =>
                        _edit(context, reload, actions[action]!),
                    itemBuilder: (context) => [
                      for (final action in actions.keys)
                        PopupMenuItem(
                          value: action,
                          child: Text(action.of(context)),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SectionHeading(
                    label: CatalogText.assignments,
                    action: CatalogText.manageAssignments,
                    onPressed: () => _edit(
                      context,
                      reload,
                      CatalogAssignmentsPage(
                        data: data,
                        template: template,
                        assignments: snapshot.assignments,
                      ),
                    ),
                  ),
                  if (snapshot.assignments.isEmpty)
                    Text(CatalogText.noAssignments.of(context)),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverList.builder(
              itemCount: snapshot.assignments.length,
              itemBuilder: (context, index) {
                final assignment = snapshot.assignments[index];
                return ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(assignment.ownerName ?? assignment.ownerId),
                  subtitle: Text(
                    (assignment.active
                            ? CatalogText.active
                            : CatalogText.inactive)
                        .of(context),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openCatalogForm(
                    context,
                    _InstanceList(
                      data: data,
                      template: template,
                      assignment: assignment,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    },
  );
}

class _InstanceList extends StatelessWidget {
  const _InstanceList({
    required this.data,
    required this.template,
    required this.assignment,
  });

  final CatalogAdminData data;
  final ManagedCatalogItem template;
  final CatalogAssignment assignment;

  Widget _form({ManagedCatalogItem? item, int nextOrder = 0}) =>
      CatalogItemForm(
        data: data,
        kind: ManagedCatalogKind.instance,
        item: item,
        parent: template,
        assignment: assignment,
        nextOrder: nextOrder,
      );

  @override
  Widget build(BuildContext context) =>
      CatalogPageData<List<ManagedCatalogItem>>(
        title: CatalogText.instances.of(context),
        load: () => data.items(
          ManagedCatalogKind.instance,
          filters: {'assignment_id': assignment.id},
        ),
        body: (context, instances, reload) => ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: instances.isEmpty ? 2 : instances.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(assignment.ownerName ?? assignment.ownerId),
                  FilledButton.icon(
                    onPressed: () => _edit(
                      context,
                      reload,
                      _form(nextOrder: _nextOrder(instances)),
                    ),
                    icon: const Icon(Icons.add),
                    label: Text(CatalogText.newInstance.of(context)),
                  ),
                ],
              );
            }
            if (instances.isEmpty) {
              return Text(CatalogText.emptyInstances.of(context));
            }
            final item = instances[index - 1];
            return ListTile(
              leading: Icon(catalogIcon(template.icon)),
              title: Text(item.title(context, parent: template)),
              subtitle: Text(item.statusLabel(context)),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _edit(context, reload, _form(item: item)),
            );
          },
        ),
      );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.label,
    required this.action,
    required this.onPressed,
  });

  final CatalogText label;
  final CatalogText action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(top: 12),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        Semantics(
          header: true,
          child: Text(
            label.of(context),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        TextButton(onPressed: onPressed, child: Text(action.of(context))),
      ],
    ),
  );
}

int _nextOrder(List<ManagedCatalogItem> entries) => entries.isEmpty
    ? 0
    : (entries.last.order + 1).clamp(-2147483648, 2147483647);

Future<void> _edit(
  BuildContext context,
  VoidCallback reload,
  Widget form,
) async {
  final changed = await openCatalogForm(context, form);
  if (changed && context.mounted) reload();
}
