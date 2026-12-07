import 'dart:async';

import 'package:flutter/material.dart';

import 'account_screens.dart';
import 'auth_form.dart';
import 'auth_repository.dart';

enum _EntryMode { signIn, invite, recoveryEmail, recoveryCode }

const _emailField = AuthField('Email address', AuthFieldKind.email);
const _passwordFields = [
  AuthField('New password', AuthFieldKind.password),
  AuthField('Confirm new password', AuthFieldKind.password),
];

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.repository});

  final AuthRepository repository;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  late final StreamSubscription<void> _subscription;
  var _generation = 0;
  var _entry = _EntryMode.signIn;
  String? _recoveryEmail;
  SessionRoute? _route;
  var _failed = false;
  var _checking = false;
  AuthRepository get _repository => widget.repository;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = _repository.sessionChanges.listen(
      (_) => unawaited(_checkSession()),
      onError: (Object _) => unawaited(_checkSession()),
    );
    unawaited(_checkSession());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkSession(clearPrevious: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription.cancel());
    super.dispose();
  }

  Future<void> _checkSession({bool clearPrevious = false}) async {
    final previous = _route;
    final generation = ++_generation;
    if (clearPrevious) {
      setState(() {
        _checking = true;
        _failed = false;
      });
    }
    try {
      final route = await _repository.readSession();
      if (!mounted || generation != _generation) return;
      setState(() {
        if (route.identity == null &&
            !route.passwordRecovery &&
            (previous?.identity != null ||
                previous?.passwordRecovery == true)) {
          _entry = _EntryMode.signIn;
          _recoveryEmail = null;
        }
        _route = route;
        _failed = false;
        _checking = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = true;
        _route = null;
        _checking = false;
      });
    }
  }

  Future<void> _signOut() async {
    try {
      await _repository.signOut();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The server could not confirm sign-out.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _entry = _EntryMode.signIn;
          _recoveryEmail = null;
        });
        await _checkSession(clearPrevious: true);
      }
    }
  }

  List<Widget> get _signOutAction => [
    TextButton(onPressed: _signOut, child: const Text('Sign out')),
  ];

  void _show(_EntryMode mode) => setState(() => _entry = mode);

  Widget _entryPage() {
    final email = _recoveryEmail;
    return AuthPage(
      title: 'Smart Deadline',
      child: switch (_entry) {
        _EntryMode.signIn => AuthForm(
          key: const ValueKey('sign-in'),
          fields: const [
            _emailField,
            AuthField('Password', AuthFieldKind.password),
          ],
          submitLabel: 'Sign in',
          onSubmit: (values, _) async {
            await _repository.signIn(values[0], values[1]);
            await _checkSession();
            return null;
          },
          children: [
            TextButton(
              onPressed: () => _show(_EntryMode.invite),
              child: const Text('Use an invitation code'),
            ),
            TextButton(
              onPressed: () => _show(_EntryMode.recoveryEmail),
              child: const Text('Forgot password?'),
            ),
          ],
        ),
        _EntryMode.invite => AuthForm(
          key: const ValueKey('invite'),
          fields: const [
            _emailField,
            AuthField('Invitation code', AuthFieldKind.code),
          ],
          submitLabel: 'Verify invitation',
          onSubmit: (values, _) async {
            await _repository.acceptInvitation(values[0], values[1]);
            await _checkSession();
            return null;
          },
          children: [_backToSignIn],
        ),
        _EntryMode.recoveryEmail => AuthForm(
          key: const ValueKey('recover-email'),
          fields: const [_emailField],
          submitLabel: 'Send recovery code',
          onSubmit: (values, _) async {
            await _repository.sendRecoveryCode(values.first);
            if (mounted) {
              setState(() {
                _recoveryEmail = values.first.trim();
                _entry = _EntryMode.recoveryCode;
              });
            }
            return null;
          },
          children: [_backToSignIn],
        ),
        _EntryMode.recoveryCode => AuthForm(
          key: const ValueKey('recover-code'),
          fields: [
            AuthField(
              'Email address',
              AuthFieldKind.email,
              initial: email ?? '',
            ),
            const AuthField('Recovery code', AuthFieldKind.code),
          ],
          submitLabel: 'Verify recovery code',
          onSubmit: (values, _) async {
            await _repository.verifyRecoveryCode(values[0], values[1]);
            await _checkSession();
            return null;
          },
          children: [
            const Text(
              'If this account can receive recovery email, a code has been sent.',
            ),
            _backToSignIn,
          ],
        ),
      },
    );
  }

  Widget get _backToSignIn => TextButton(
    onPressed: () => _show(_EntryMode.signIn),
    child: const Text('Back to sign in'),
  );

  Widget _passwordPage({required bool recovery, bool needsPassword = true}) =>
      AuthPage(
        title: recovery ? 'Reset password' : 'Finish account setup',
        actions: _signOutAction,
        child: AuthForm(
          key: ValueKey(
            recovery ? 'reset-password' : 'onboarding:$needsPassword',
          ),
          fields: recovery || needsPassword ? _passwordFields : const [],
          selectLanguage: !recovery,
          submitLabel: recovery ? 'Reset password' : 'Activate account',
          onSubmit: (values, language) async {
            if (recovery || needsPassword) {
              if (passwordIssue(values) case final issue?) return issue;
            }
            if (recovery) {
              await _repository.completeRecovery(values.first);
            } else {
              await _repository.completeOnboarding(
                needsPassword ? values.first : null,
                language,
              );
            }
            await _checkSession();
            return null;
          },
        ),
      );

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeSemantics(
        excluding: _checking,
        child: IgnorePointer(ignoring: _checking, child: _routePage()),
      ),
      if (_checking)
        const Material(
          child: Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Verifying session',
            ),
          ),
        ),
    ],
  );

  Widget _routePage() {
    final route = _route;
    if (route == null) {
      return AuthPage(
        title: 'Smart Deadline',
        actions: _failed ? _signOutAction : null,
        child: _failed
            ? Column(
                children: [
                  const Text('Your session could not be verified.'),
                  TextButton(
                    onPressed: () => _checkSession(clearPrevious: true),
                    child: const Text('Try again'),
                  ),
                ],
              )
            : const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Verifying session',
                ),
              ),
      );
    }
    if (route.passwordRecovery) return _passwordPage(recovery: true);
    final identity = route.identity;
    if (identity == null) return _entryPage();
    if (identity.status == AccountStatus.pending &&
        identity.role == AccountRole.user) {
      return _passwordPage(
        recovery: false,
        needsPassword: identity.needsPassword,
      );
    }
    if (identity.status != AccountStatus.active) {
      return AuthPage(
        title: 'Account unavailable',
        actions: _signOutAction,
        child: const Text('Contact your administrator for access.'),
      );
    }
    if (identity.needsPassword) {
      return AuthPage(
        title: 'Sign in again',
        child: Column(
          children: [
            const Text('Sign in with your password to continue.'),
            FilledButton(
              onPressed: _signOut,
              child: const Text('Return to sign in'),
            ),
          ],
        ),
      );
    }
    if (identity.needsMfa) {
      return _MfaPage(
        key: ValueKey('mfa:${identity.userId}'),
        repository: _repository,
        afterVerification: _checkSession,
        actions: _signOutAction,
      );
    }
    if (identity.role == AccountRole.admin) {
      return AdminAccountsPage(
        key: ValueKey('admin:${identity.userId}'),
        repository: _repository,
        identity: identity,
        signOut: _signOut,
      );
    }
    return AccountPage(
      key: ValueKey('member:${identity.userId}'),
      repository: _repository,
      identity: identity,
      signOut: _signOut,
    );
  }
}

class _MfaPage extends StatefulWidget {
  const _MfaPage({
    super.key,
    required this.repository,
    required this.afterVerification,
    required this.actions,
  });

  final AuthRepository repository;
  final Future<void> Function() afterVerification;
  final List<Widget> actions;

  @override
  State<_MfaPage> createState() => _MfaPageState();
}

class _MfaPageState extends State<_MfaPage> {
  late Future<List<String>> _factors;
  TotpSetup? _setup;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _factors = widget.repository.verifiedFactors();
  }

  @override
  Widget build(BuildContext context) => AuthPage(
    title: 'Verify administrator',
    actions: widget.actions,
    child: FutureBuilder<List<String>>(
      future: _factors,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return TextButton(
            onPressed: () =>
                setState(() => _factors = widget.repository.verifiedFactors()),
            child: const Text('Retry loading authenticators'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final factors = snapshot.data!;
        final setup = _setup;
        if (setup == null && factors.isEmpty) {
          return AuthForm(
            key: const ValueKey('enroll-totp'),
            fields: const [],
            submitLabel: 'Set up an authenticator',
            onSubmit: (_, _) async {
              final enrolled = await widget.repository.enrollTotp();
              if (mounted) setState(() => _setup = enrolled);
              return null;
            },
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (setup != null) ...[
              const Text(
                'Enter this setup key in your authenticator, then enter the six-digit code.',
              ),
              const SizedBox(height: 12),
              SelectableText(setup.secret, textDirection: TextDirection.ltr),
              const SizedBox(height: 12),
            ] else if (factors.length > 1)
              DropdownButtonFormField<String>(
                initialValue: _selected ?? factors.first,
                decoration: const InputDecoration(labelText: 'Authenticator'),
                items: [
                  for (var i = 0; i < factors.length; i++)
                    DropdownMenuItem(
                      value: factors[i],
                      child: Text('Authenticator ${i + 1}'),
                    ),
                ],
                onChanged: (value) => setState(() => _selected = value),
              ),
            AuthForm(
              key: const ValueKey('verify-totp'),
              fields: const [
                AuthField('Authenticator code', AuthFieldKind.code),
              ],
              submitLabel: 'Verify code',
              onSubmit: (values, _) async {
                if (values.first.length != 6) {
                  return 'Enter the six-digit code.';
                }
                await widget.repository.verifyTotp(
                  setup?.id ?? _selected ?? factors.first,
                  values.first,
                );
                await widget.afterVerification();
                return null;
              },
            ),
          ],
        );
      },
    ),
  );
}
