import 'package:flutter/material.dart';

import '../catalog_icons.dart';
import 'catalog_admin_data.dart';
import 'catalog_admin_text.dart';
import 'catalog_admin_widgets.dart';

class CatalogItemForm extends StatefulWidget {
  const CatalogItemForm({
    super.key,
    required this.data,
    required this.kind,
    this.item,
    this.parent,
    this.assignment,
    this.nextOrder = 0,
  });

  final CatalogAdminData data;
  final ManagedCatalogKind kind;
  final ManagedCatalogItem? item;
  final ManagedCatalogItem? parent;
  final CatalogAssignment? assignment;
  final int nextOrder;

  @override
  State<CatalogItemForm> createState() => _CatalogItemFormState();
}

class _CatalogItemFormState extends State<CatalogItemForm> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _names = {
    for (final locale in ['en', 'fr', 'ar'])
      locale: TextEditingController(text: widget.item?.names[locale]),
  };
  late final _order = TextEditingController(
    text: (widget.item?.order ?? widget.nextOrder).toString(),
  );
  late var _status = widget.item?.publication ?? CatalogPublication.published;
  late String? _icon = widget.item?.icon;
  late var _inherit = !(widget.item?.customName ?? false);
  Object? _error;
  bool _busy = false;

  bool get _instance => widget.kind == ManagedCatalogKind.instance;

  @override
  void dispose() {
    for (final field in _names.values) {
      field.dispose();
    }
    _order.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final previousStatus = widget.item?.publication;
    final prompt = switch (_status) {
      CatalogPublication.archived
          when previousStatus != _status && widget.item != null =>
        CatalogText.archiveNotice,
      CatalogPublication.draft
          when previousStatus == CatalogPublication.published =>
        CatalogText.unpublishNotice,
      _ => null,
    };
    if (prompt != null &&
        !await confirmCatalogChange(
          context,
          action: CatalogText.save,
          message: prompt.of(context),
        )) {
      return;
    }
    if (!mounted) return;
    await _submit(
      () => widget.data.saveItem(
        kind: widget.kind,
        id: widget.item?.id,
        templateId: widget.parent?.id,
        assignmentId: widget.assignment?.id,
        publication: _status,
        icon: _icon,
        order: localizedInteger(_order.text)!,
        names: _instance && _inherit
            ? null
            : _names.map(
                (locale, field) => MapEntry(locale, field.text.trim()),
              ),
      ),
    );
  }

  Future<void> _delete() async {
    if (await confirmCatalogChange(
          context,
          action: CatalogText.delete,
          message: CatalogText.deleteNotice.of(context),
        ) &&
        mounted) {
      await _submit(() => widget.data.delete(widget.item!));
    }
  }

  Future<void> _submit(Future<void> Function() change) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await change();
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (widget.kind) {
      ManagedCatalogKind.template =>
        widget.item == null
            ? CatalogText.newCategory
            : CatalogText.editCategory,
      ManagedCatalogKind.type =>
        widget.item == null ? CatalogText.newType : CatalogText.editType,
      ManagedCatalogKind.instance =>
        widget.item == null
            ? CatalogText.newInstance
            : CatalogText.editInstance,
    };
    final languageLabels = {
      'en': CatalogText.englishName,
      'fr': CatalogText.frenchName,
      'ar': CatalogText.arabicName,
    };
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(title.of(context))),
        body: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (widget.parent case final parent?)
                Text(
                  parent.title(context),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              if (_instance)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(CatalogText.inheritNames.of(context)),
                  value: _inherit,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _inherit = value),
                ),
              if (!_instance || !_inherit)
                for (final entry in languageLabels.entries)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(bottom: 12),
                    child: TextFormField(
                      controller: _names[entry.key],
                      enabled: !_busy,
                      maxLength: 160,
                      textDirection: entry.key == 'ar'
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: entry.value.of(context),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? CatalogText.requiredName.of(context)
                          : null,
                    ),
                  ),
              TextFormField(
                controller: _order,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                ),
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: CatalogText.order.of(context),
                ),
                validator: (value) => localizedInteger(value) == null
                    ? CatalogText.enterInteger.of(context)
                    : null,
              ),
              if (!_instance)
                DropdownButtonFormField<String>(
                  initialValue: _icon ?? '',
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: CatalogText.icon.of(context),
                  ),
                  items: [
                    for (final icon in {'', ...catalogIcons.keys, ?_icon})
                      DropdownMenuItem(
                        value: icon,
                        child: Row(
                          children: [
                            Icon(catalogIcon(icon)),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(catalogIconLabel(context, icon)),
                            ),
                          ],
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                          _icon = value == '' ? null : value;
                        }),
                ),
              if (_instance)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(CatalogText.active.of(context)),
                  value: _status == CatalogPublication.published,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                          _status = value
                              ? CatalogPublication.published
                              : CatalogPublication.archived;
                        }),
                )
              else
                DropdownButtonFormField<CatalogPublication>(
                  initialValue: _status,
                  decoration: InputDecoration(
                    labelText: CatalogText.publication.of(context),
                  ),
                  items: [
                    for (final status in CatalogPublication.values)
                      DropdownMenuItem(
                        value: status,
                        child: Text(status.label(context)),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _status = value!),
                ),
              if (_error case final error?) CatalogActionError(error: error),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(CatalogText.save.of(context)),
              ),
              if (widget.item?.publication == CatalogPublication.archived)
                TextButton(
                  onPressed: _busy ? null : _delete,
                  child: Text(CatalogText.delete.of(context)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class CatalogRulePage extends StatelessWidget {
  const CatalogRulePage({super.key, required this.data, required this.item});

  final CatalogAdminData data;
  final ManagedCatalogItem item;

  @override
  Widget build(BuildContext context) =>
      CatalogPageData<({CatalogRule? override, CatalogRule inherited})>(
        title: CatalogText.overrideRule.of(context),
        load: () => data.rules(item),
        refreshable: false,
        body: (_, rules, _) => _CatalogRuleForm(
          data: data,
          item: item,
          rule: rules.override ?? rules.inherited,
          overrides: rules.override != null,
        ),
      );
}

/// Edits the global reminder rule that every category inherits.
class GlobalRulePage extends StatelessWidget {
  const GlobalRulePage({super.key, required this.data});

  final CatalogAdminData data;

  @override
  Widget build(BuildContext context) => CatalogPageData<CatalogRule>(
    title: CatalogText.globalRule.of(context),
    load: data.globalRule,
    refreshable: false,
    body: (_, rule, _) =>
        _CatalogRuleForm(data: data, item: null, rule: rule, overrides: false),
  );
}

class _CatalogRuleForm extends StatefulWidget {
  const _CatalogRuleForm({
    required this.data,
    required this.item,
    required this.rule,
    required this.overrides,
  });

  final CatalogAdminData data;

  /// Null for the global default rule.
  final ManagedCatalogItem? item;
  final CatalogRule rule;
  final bool overrides;

  @override
  State<_CatalogRuleForm> createState() => _CatalogRuleFormState();
}

class _CatalogRuleFormState extends State<_CatalogRuleForm> {
  final _form = GlobalKey<FormState>();
  late final _lead = TextEditingController(
    text: widget.rule.leadDays.toString(),
  );
  late final _overdue = TextEditingController(
    text: widget.rule.overdueDays.toString(),
  );
  late var _time = TimeOfDay(
    hour: widget.rule.localMinute ~/ 60,
    minute: widget.rule.localMinute % 60,
  );
  late var _daily = widget.rule.daily;
  late var _high = widget.rule.highPriority;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _lead.dispose();
    _overdue.dispose();
    super.dispose();
  }

  Future<void> _selectTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: _time,
      useRootNavigator: false,
    );
    if (time != null && mounted) setState(() => _time = time);
  }

  Future<void> _submit(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await _submit(
      () => widget.data.saveRule(
        widget.item,
        CatalogRule(
          leadDays: localizedInteger(_lead.text)!,
          localMinute: _time.hour * 60 + _time.minute,
          daily: _daily,
          overdueDays: localizedInteger(_overdue.text)!,
          highPriority: _high,
        ),
      ),
    );
  }

  Future<void> _remove() async {
    if (await confirmCatalogChange(
          context,
          action: CatalogText.removeOverride,
          message: CatalogText.removeOverrideNotice.of(context),
        ) &&
        mounted) {
      await _submit(() => widget.data.removeRule(widget.item!));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (widget.item == null)
            Text(CatalogText.globalRuleNotice.of(context))
          else if (!widget.overrides)
            Text(CatalogText.inheritedRule.of(context)),
          TextFormField(
            controller: _lead,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: CatalogText.leadDays.of(context),
            ),
            validator: (value) => (localizedInteger(value) ?? -1) < 0
                ? CatalogText.enterInteger.of(context)
                : null,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(CatalogText.reminderTime.of(context)),
            subtitle: Text(_time.format(context)),
            trailing: const Icon(Icons.schedule),
            onTap: _busy ? null : _selectTime,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(CatalogText.daily.of(context)),
            value: _daily,
            onChanged: _busy ? null : (value) => setState(() => _daily = value),
          ),
          TextFormField(
            controller: _overdue,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: CatalogText.overdue.of(context),
            ),
            validator: (value) {
              final days = localizedInteger(value);
              return days == null || days < 0 || days > 7
                  ? CatalogText.chooseOverdueDays.of(context)
                  : null;
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(CatalogText.highPriority.of(context)),
            value: _high,
            onChanged: _busy ? null : (value) => setState(() => _high = value),
          ),
          if (_error case final error?) CatalogActionError(error: error),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(CatalogText.save.of(context)),
          ),
          if (widget.overrides)
            TextButton(
              onPressed: _busy ? null : _remove,
              child: Text(CatalogText.removeOverride.of(context)),
            ),
        ],
      ),
    ),
  );
}
