import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';
import '../theme/appearance_settings.dart';

enum AuthFieldKind { email, password, code, text }

String? passwordIssue(List<String> fields, AppLocalizations text) {
  if (fields.first.length < 8) return text.passwordLength;
  if (fields.first != fields[1]) return text.passwordsMismatch;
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
    backgroundColor: scaffoldCanvasColor(context),
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Card(
              child: Padding(padding: const EdgeInsets.all(20), child: child),
            ),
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
    this.onLanguageChanged,
    this.secondaryLabel,
    this.onSecondary,
    this.intro,
    this.children = const [],
  });

  final List<AuthField> fields;
  final String submitLabel;
  final Future<String?> Function(List<String>, String) onSubmit;
  final ValueChanged<String>? onLanguageChanged;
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
  var _busy = false;
  var _hasValidated = false;
  Locale? _locale;
  String? _message;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context);
    if (_locale != null && _locale != language) {
      _message = null;
      if (_hasValidated) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _form.currentState?.validate();
        });
      }
    }
    _locale = language;
  }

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
        final message = context.l10n.authRequestFailed;
        setState(() => _message = message);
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
    _hasValidated = true;
    if (!_form.currentState!.validate()) return;
    final values = _controllers
        .map((controller) => controller.text)
        .toList(growable: false);
    final language = Localizations.localeOf(context).languageCode;
    _run(() => widget.onSubmit(values, language), clear: true);
  }

  Widget _buildField(AuthField field, TextEditingController controller) {
    final password = field.kind == AuthFieldKind.password;
    final code = field.kind == AuthFieldKind.code;
    final text = context.l10n;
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
        textDirection: field.kind == AuthFieldKind.text
            ? null
            : TextDirection.ltr,
        enableSuggestions: !password && !code,
        autocorrect: !password && !code,
        keyboardType: switch (field.kind) {
          AuthFieldKind.email => TextInputType.emailAddress,
          AuthFieldKind.code => TextInputType.number,
          _ => TextInputType.text,
        },
        inputFormatters: code
            ? [_localizedDigits, FilteringTextInputFormatter.digitsOnly]
            : null,
        validator: (value) {
          final input = password ? (value ?? '') : (value ?? '').trim();
          if (input.isEmpty) return field.required ? text.fieldRequired : null;
          if (field.kind == AuthFieldKind.email &&
              !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(input)) {
            return text.emailInvalid;
          }
          if (code && (input.length < 6 || input.length > 10)) {
            return text.verificationCodeInvalid;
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
        if (widget.onLanguageChanged case final onChanged?)
          LanguagePicker(onChanged: _busy ? null : onChanged),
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
        if (_busy)
          LinearProgressIndicator(semanticsLabel: context.l10n.working),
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

final _localizedDigits = TextInputFormatter.withFunction((_, value) {
  final ascii = value.text.replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (match) {
    final digit = match[0]!.codeUnitAt(0);
    return '${digit >= 0x06f0 ? digit - 0x06f0 : digit - 0x0660}';
  });
  return value.copyWith(text: ascii);
});
