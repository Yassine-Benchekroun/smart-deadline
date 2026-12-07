import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum AuthFieldKind { email, password, code, text }

String? passwordIssue(List<String> fields) {
  if (fields.first.length < 8) return 'Use at least eight characters.';
  if (fields.first != fields[1]) return 'The passwords do not match.';
  return null;
}

class AuthField {
  const AuthField(
    this.label,
    this.kind, {
    this.required = true,
    this.initial = '',
  });

  final String label;
  final AuthFieldKind kind;
  final bool required;
  final String initial;
}

class AuthPage extends StatelessWidget {
  const AuthPage({
    super.key,
    required this.title,
    required this.child,
    this.actions,
  });

  final String title;
  final Widget child;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class AuthForm extends StatefulWidget {
  const AuthForm({
    super.key,
    required this.fields,
    required this.submitLabel,
    required this.onSubmit,
    this.selectLanguage = false,
    this.secondaryLabel,
    this.onSecondary,
    this.intro,
    this.children = const [],
  });

  final List<AuthField> fields;
  final String submitLabel;
  final Future<String?> Function(List<String>, String) onSubmit;
  final bool selectLanguage;
  final String? secondaryLabel;
  final Future<String?> Function()? onSecondary;
  final Widget? intro;
  final List<Widget> children;

  @override
  State<AuthForm> createState() => _AuthFormState();
}

class _AuthFormState extends State<AuthForm> {
  final _form = GlobalKey<FormState>();
  late final _controllers = widget.fields
      .map((field) => TextEditingController(text: field.initial))
      .toList(growable: false);
  var _language = 'en';
  var _busy = false;
  String? _message;

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _run(
    Future<String?> Function() action, {
    bool clear = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final message = await action();
      if (mounted) setState(() => _message = message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Could not complete the request. Check the information and try again.',
        );
      }
    } finally {
      if (mounted) {
        if (clear) {
          for (var i = 0; i < widget.fields.length; i++) {
            if (widget.fields[i].kind == AuthFieldKind.password ||
                widget.fields[i].kind == AuthFieldKind.code) {
              _controllers[i].clear();
            }
          }
        }
        setState(() => _busy = false);
      }
    }
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final values = _controllers
        .map((controller) => controller.text)
        .toList(growable: false);
    _run(() => widget.onSubmit(values, _language), clear: true);
  }

  Widget _buildField(AuthField field, TextEditingController controller) {
    final password = field.kind == AuthFieldKind.password;
    final code = field.kind == AuthFieldKind.code;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: controller,
        enabled: !_busy,
        decoration: InputDecoration(
          labelText: field.label,
          border: const OutlineInputBorder(),
        ),
        obscureText: password,
        enableSuggestions: !password && !code,
        autocorrect: !password && !code,
        keyboardType: switch (field.kind) {
          AuthFieldKind.email => TextInputType.emailAddress,
          AuthFieldKind.code => TextInputType.number,
          _ => TextInputType.text,
        },
        inputFormatters: code ? [FilteringTextInputFormatter.digitsOnly] : null,
        validator: (value) {
          final input = password ? (value ?? '') : (value ?? '').trim();
          if (input.isEmpty) return field.required ? 'Required' : null;
          if (field.kind == AuthFieldKind.email &&
              !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(input)) {
            return 'Enter a valid email address';
          }
          if (code && (input.length < 6 || input.length > 10)) {
            return 'Enter the verification code';
          }
          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.intro case final intro?) ...[
          intro,
          const SizedBox(height: 12),
        ],
        for (var i = 0; i < widget.fields.length; i++)
          _buildField(widget.fields[i], _controllers[i]),
        if (widget.selectLanguage)
          DropdownButtonFormField<String>(
            initialValue: _language,
            decoration: const InputDecoration(labelText: 'Preferred language'),
            items: const [
              DropdownMenuItem(value: 'en', child: Text('English')),
              DropdownMenuItem(value: 'fr', child: Text('Français')),
              DropdownMenuItem(value: 'ar', child: Text('العربية')),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() => _language = value ?? 'en'),
          ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(widget.submitLabel),
        ),
        if (widget.onSecondary case final action?)
          TextButton(
            onPressed: _busy ? null : () => _run(action),
            child: Text(widget.secondaryLabel!),
          ),
        if (_busy) const LinearProgressIndicator(semanticsLabel: 'Working'),
        if (_message case final message?)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(message),
            ),
          ),
        ...widget.children,
      ],
    ),
  );
}
