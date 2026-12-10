import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'deadline_labels.dart';
import 'deadline_models.dart';

typedef DeadlineMetadata = ({String? notes, String? amountMad});

Future<DeadlineMetadata?> editDeadlineMetadata(
  BuildContext context,
  DashboardDeadline deadline,
) => showDialog<DeadlineMetadata>(
  context: context,
  useRootNavigator: false,
  builder: (context) => _MetadataForm(deadline: deadline),
);

class _MetadataForm extends StatefulWidget {
  const _MetadataForm({required this.deadline});

  final DashboardDeadline deadline;

  @override
  State<_MetadataForm> createState() => _MetadataFormState();
}

class _MetadataFormState extends State<_MetadataForm> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: widget.deadline.amountMad);
  late final _notes = TextEditingController(text: widget.deadline.notes);
  static final _amountPattern = RegExp(r'^[0-9]{1,12}(?:\.[0-9]{1,2})?$');

  @override
  void dispose() {
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  String _decimal(String input) {
    final value = String.fromCharCodes(
      input.trim().runes.map(
        (digit) => switch (digit) {
          >= 0x0660 && <= 0x0669 => digit - 0x0660 + 0x30,
          >= 0x06f0 && <= 0x06f9 => digit - 0x06f0 + 0x30,
          0x066b || 0x2c => 0x2e,
          _ => digit,
        },
      ),
    );
    return value.startsWith('.')
        ? '0$value'
        : value.replaceFirst(RegExp(r'^0+(?=[0-9])'), '');
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final amount = _decimal(_amount.text);
    final notes = _notes.text;
    Navigator.pop<DeadlineMetadata>(context, (
      notes: notes.trim().isEmpty ? null : notes,
      amountMad: amount.isEmpty ? null : amount,
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(DeadlineDetailLabel.editDetails.of(context)),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: DeadlineDetailLabel.amountMad.of(context),
            ),
            validator: (value) {
              final amount = _decimal(value ?? '');
              return amount.isNotEmpty && !_amountPattern.hasMatch(amount)
                  ? DeadlineDetailLabel.amountInvalid.of(context)
                  : null;
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _notes,
            keyboardType: TextInputType.multiline,
            maxLines: 5,
            minLines: 2,
            decoration: InputDecoration(
              labelText: DeadlineDetailLabel.notes.of(context),
            ),
            validator: (value) => (value?.runes.length ?? 0) > 4000
                ? DeadlineDetailLabel.notesTooLong.of(context)
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(DeadlineDetailLabel.save.of(context)),
      ),
    ],
  );
}
