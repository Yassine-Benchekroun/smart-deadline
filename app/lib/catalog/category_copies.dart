import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'catalog_icons.dart';
import 'catalog_repository.dart';

/// A category the user can add another copy of, such as Vehicle.
class CopyableCategory {
  const CopyableCategory({
    required this.templateId,
    required this.name,
    this.icon,
  });

  final String templateId;
  final String name;
  final String? icon;
}

/// The localized message for a refused or failed copy change.
String categoryCopyError(BuildContext context, Object error) {
  final labels = context.l10n;
  return switch (categoryCopyProblem(error)) {
    CategoryCopyProblem.duplicateName => labels.copyDuplicate,
    CategoryCopyProblem.lastCopy => labels.copyLastCopy,
    CategoryCopyProblem.tooMany => labels.copyTooMany,
    CategoryCopyProblem.other => labels.copyFailed,
  };
}

/// Asks for a category and a name, then adds the copy.
/// Returns the saved name, or null when the user cancelled.
Future<String?> showAddCopyDialog(
  BuildContext context, {
  required CategoryCopyEditor editor,
  required List<CopyableCategory> categories,
  String? initialTemplateId,
}) => showDialog<String>(
  context: context,
  builder: (context) => _CopyNameDialog(
    categories: categories,
    initialTemplateId: initialTemplateId ?? categories.firstOrNull?.templateId,
    save: (templateId, name) => editor.create(templateId!, name),
  ),
);

/// Asks for a new name for one copy and saves it.
Future<String?> showRenameCopyDialog(
  BuildContext context, {
  required CategoryCopyEditor editor,
  required String instanceId,
  required String currentName,
}) => showDialog<String>(
  context: context,
  builder: (context) => _CopyNameDialog(
    initialName: currentName,
    save: (_, name) => editor.rename(instanceId, name),
  ),
);

/// Confirms, then removes one copy. Returns true when it was removed.
Future<bool> confirmRemoveCopy(
  BuildContext context, {
  required CategoryCopyEditor editor,
  required String instanceId,
  required String name,
}) async {
  final labels = context.l10n;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(labels.copyRemoveTitle(name)),
      content: Text(labels.copyRemoveBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(labels.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(labels.copyRemove),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    await editor.remove(instanceId);
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text(categoryCopyError(context, error))),
        );
    }
    return false;
  }
}

class _CopyNameDialog extends StatefulWidget {
  const _CopyNameDialog({
    required this.save,
    this.categories,
    this.initialTemplateId,
    this.initialName = '',
  });

  /// Shown only when adding a copy.
  final List<CopyableCategory>? categories;
  final String? initialTemplateId;
  final String initialName;
  final Future<void> Function(String? templateId, String name) save;

  @override
  State<_CopyNameDialog> createState() => _CopyNameDialogState();
}

class _CopyNameDialogState extends State<_CopyNameDialog> {
  late final _name = TextEditingController(text: widget.initialName);
  late String? _templateId = widget.initialTemplateId;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final labels = context.l10n;
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isEmpty) {
      setState(() => _error = labels.copyNameRequired);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(_templateId, name);
      if (mounted) Navigator.pop(context, name);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = categoryCopyError(context, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final categories = widget.categories;
    final adding = categories != null;
    return AlertDialog(
      title: Text(adding ? labels.copyAddTitle : labels.copyRenameTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (adding) ...[
              Text(labels.copyAddHint),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: const ValueKey('copy-category'),
                initialValue: _templateId,
                isExpanded: true,
                decoration: InputDecoration(labelText: labels.copyCategory),
                items: [
                  for (final category in categories)
                    DropdownMenuItem(
                      value: category.templateId,
                      child: Row(
                        children: [
                          Icon(catalogIcon(category.icon), size: 20),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              category.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _templateId = value),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const ValueKey('copy-name'),
              controller: _name,
              autofocus: true,
              enabled: !_saving,
              maxLength: categoryCopyNameLimit,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: labels.copyName,
                hintText: labels.copyNameExample,
                errorText: _error,
                errorMaxLines: 4,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(labels.cancel),
        ),
        FilledButton(
          onPressed: _saving || (adding && _templateId == null)
              ? null
              : _submit,
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(labels.copySave),
        ),
      ],
    );
  }
}
