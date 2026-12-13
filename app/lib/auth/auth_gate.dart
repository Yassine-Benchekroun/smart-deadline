import 'dart:async';

import 'package:flutter/material.dart';

import '../admin/admin_data.dart';
import '../admin/admin_screens.dart';
import '../l10n/l10n.dart';
import '../sync/live_updates.dart';
import 'account_screens.dart';
import 'auth_form.dart';
import 'auth_repository.dart';
import 'switch_account.dart';

/// Settings > Switch account: choosing a saved account or adding one.
enum _Switching { none, choose, add }

enum _EntryMode { signIn, invite, recoveryEmail, recoveryCode }

typedef CatalogBuilder = Widget Function(
  BuildContext context,
  AccountIdentity identity,
  VoidCallback close,
);

typedef DashboardBuilder = Widget Function(
  BuildContext context,
  AccountIdentity identity, {
  Widget? profile,
  AccountSummary? owner,
  VoidCallback? onClose,
});

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    required this.repository,
    required this.onLanguageChanged,
    this.catalogBuilder,
    this.dashboardBuilder,
    this.liveUpdates,
    this.adminData,
    this.ruleEditor,
  });

  final AuthRepository repository;

  /// Administrator read models; without them admins see accounts only.
  final AdminData? adminData;
  final WidgetBuilder? ruleEditor;

  /// Private refresh signals for the signed-in account, when configured.
  final RefreshSource? liveUpdates;
  final ValueChanged<String?> onLanguageChanged;
  final CatalogBuilder? catalogBuilder;
  final DashboardBuilder? dashboardBuilder;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  late final StreamSubscription<void> _subscription;
  StreamSubscription<void>? _liveSubscription;
  var _generation = 0;
  var _entry = _EntryMode.signIn;
  String? _recoveryEmail;
  SessionRoute? _route;
  String? _guestLanguage;
  String? _pendingLanguage;
  Object? _languageChange;
  var _languageRevision = 0;
  var _catalogOpen = false;
  AccountSummary? _deadlineOwner;
  var _adminSection = AdminSection.overview;
  var _switching = _Switching.none;
  // Rebuilds the signed-in screens (and re-registers reminders) after a
  // switch was cancelled or failed.
  var _epoch = 0;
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
    // A refresh signal may mean deactivation, a role or language change, so
    // the gate re-reads the account; open screens reload their own data.
    _liveSubscription = widget.liveUpdates?.refreshes.listen(
      (_) => unawaited(_checkSession()),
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
    unawaited(_liveSubscription?.cancel());
    widget.liveUpdates?.watch(null);
    super.dispose();
  }

  Future<void> _checkSession({bool clearPrevious = false}) async {
    final previous = _route;
    final generation = ++_generation;
    final languageRevision = _languageRevision;
    if (clearPrevious) {
      setState(() {
        _checking = true;
        _failed = false;
      });
    }
    try {
      var route = await _repository.readSession();
      if (!mounted || generation != _generation) return;
      final current = _route?.identity;
      final identity = route.identity;
      if (languageRevision != _languageRevision &&
          current?.userId == identity?.userId &&
          current?.language != null) {
        route = SessionRoute(
          identity: identity!.withLanguage(current!.language!),
        );
      }
      setState(() {
        if (current?.userId != identity?.userId ||
            current?.role != identity?.role ||
            identity?.status != AccountStatus.active ||
            identity?.needsPassword == true ||
            identity?.needsMfa == true) {
          _pendingLanguage = null;
          _languageChange = null;
          _catalogOpen = false;
          _deadlineOwner = null;
          _adminSection = AdminSection.overview;
          _switching = _Switching.none;
        }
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
      _followLiveUpdates();
      _applyLanguage();
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = true;
        _route = null;
        _checking = false;
        _pendingLanguage = null;
        _languageChange = null;
        _catalogOpen = false;
        _deadlineOwner = null;
        _switching = _Switching.none;
      });
      _followLiveUpdates();
      _applyLanguage();
    }
  }

  void _followLiveUpdates() {
    final identity = _route?.identity;
    final signedIn =
        identity != null &&
        identity.status == AccountStatus.active &&
        !identity.needsPassword &&
        !identity.needsMfa;
    widget.liveUpdates?.watch(signedIn ? identity.userId : null);
  }

  void _applyLanguage() => widget.onLanguageChanged(
    _pendingLanguage ?? _route?.identity?.language ?? _guestLanguage,
  );

  void _changeGuestLanguage(String language) {
    _guestLanguage = language;
    _applyLanguage();
  }

  Future<void> _saveLanguage(String language) async {
    final identity = _route?.identity;
    if (_languageChange != null ||
        identity == null ||
        identity.language == language) {
      return;
    }

    final change = Object();
    setState(() {
      _pendingLanguage = language;
      _languageChange = change;
    });
    _applyLanguage();

    try {
      await _repository.setLanguage(language);
      if (!mounted || _languageChange != change) return;
      final current = _route!.identity!;
      setState(() {
        _route = SessionRoute(identity: current.withLanguage(language));
        _languageRevision += 1;
        _pendingLanguage = null;
        _languageChange = null;
      });
      _applyLanguage();
    } catch (_) {
      if (!mounted || _languageChange != change) return;
      setState(() {
        _pendingLanguage = null;
        _languageChange = null;
      });
      _applyLanguage();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _route?.identity?.userId != identity.userId) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.languageSaveFailed)),
        );
      });
    }
  }

  Future<void> _signOut() async {
    try {
      await _repository.signOut();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.signOutFailed)));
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
    IconButton(
      onPressed: _signOut,
      tooltip: context.l10n.signOut,
      icon: const Icon(Icons.logout),
    ),
  ];

  void _show(_EntryMode mode) => setState(() => _entry = mode);

  Future<void> _openSwitcher() async {
    List<SavedAccount> saved;
    try {
      saved = await _repository.savedAccounts();
    } catch (_) {
      saved = const [];
    }
    if (!mounted) return;
    if (saved.isEmpty) {
      await _addAccount();
    } else {
      setState(() => _switching = _Switching.choose);
    }
  }

  /// Keeps the current account on the phone and shows the sign-in screen.
  Future<void> _addAccount() async {
    setState(() => _checking = true);
    try {
      await _repository.keepCurrentAccount();
    } finally {
      if (mounted) {
        setState(() {
          _checking = false;
          _entry = _EntryMode.signIn;
          _recoveryEmail = null;
          _switching = _Switching.add;
        });
      }
    }
  }

  Future<void> _closeSwitcher() async {
    if (_switching == _Switching.add) {
      try {
        await _repository.resumeCurrentAccount();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _switching = _Switching.none;
      _entry = _EntryMode.signIn;
      _epoch += 1;
    });
  }

  Future<void> _switchTo(String userId) async {
    final before = _route?.identity?.userId;
    setState(() => _checking = true);
    try {
      await _repository.switchAccount(userId);
    } catch (_) {
      var kept = false;
      try {
        kept = (await _repository.savedAccounts()).any(
          (account) => account.userId == userId,
        );
      } catch (_) {}
      if (mounted) {
        final text = context.l10n;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              kept ? text.switchAccountFailed : text.savedAccountExpired,
            ),
          ),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _switching = _Switching.none;
      _entry = _EntryMode.signIn;
      if (before != null) _epoch += 1;
    });
    await _checkSession(clearPrevious: true);
  }

  Widget _entryPage({bool adding = false}) {
    final text = context.l10n;
    final email = _recoveryEmail;
    final emailField = AuthField(text.emailAddress, AuthFieldKind.email);
    final page = AuthPage(
      title: adding ? text.addAnotherAccount : text.appTitle,
      actions: adding
          ? [
              IconButton(
                key: const ValueKey('cancel-add-account'),
                onPressed: _closeSwitcher,
                tooltip: text.backToCurrentAccount,
                icon: const Icon(Icons.close),
              ),
            ]
          : [LanguageMenu(onSelected: _changeGuestLanguage)],
      child: switch (_entry) {
        _EntryMode.signIn => AuthForm(
          key: ValueKey(adding ? 'add-account' : 'sign-in'),
          intro: adding ? Text(text.addAccountIntro) : null,
          fields: [
            emailField,
            AuthField(text.password, AuthFieldKind.password),
          ],
          submitLabel: text.signIn,
          onSubmit: (values, _) async {
            await _repository.signIn(values[0], values[1]);
            if (mounted) setState(() => _switching = _Switching.none);
            await _checkSession();
            return null;
          },
          children: [
            TextButton(
              onPressed: () => _show(_EntryMode.invite),
              child: Text(text.inviteCodeEntry),
            ),
            // Recovery marks this phone's session, so it is offered only
            // when no account is signed in.
            if (!adding)
              TextButton(
                onPressed: () => _show(_EntryMode.recoveryEmail),
                child: Text(text.forgotPassword),
              ),
            if (!adding)
              SavedAccountsList(
                key: ValueKey('saved-on-entry:$_epoch'),
                repository: _repository,
                onSelected: _switchTo,
              ),
          ],
        ),
        _EntryMode.invite => AuthForm(
          key: const ValueKey('invite'),
          fields: [
            emailField,
            AuthField(text.invitationCode, AuthFieldKind.code),
          ],
          submitLabel: text.verifyInvitation,
          onSubmit: (values, _) async {
            await _repository.acceptInvitation(values[0], values[1]);
            if (mounted) setState(() => _switching = _Switching.none);
            await _checkSession();
            return null;
          },
          children: [_backToSignIn],
        ),
        _EntryMode.recoveryEmail => AuthForm(
          key: const ValueKey('recover-email'),
          fields: [emailField],
          submitLabel: text.sendRecoveryCode,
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
              text.emailAddress,
              AuthFieldKind.email,
              initial: email ?? '',
            ),
            AuthField(text.recoveryCode, AuthFieldKind.code),
          ],
          submitLabel: text.verifyRecoveryCode,
          onSubmit: (values, _) async {
            await _repository.verifyRecoveryCode(values[0], values[1]);
            await _checkSession();
            return null;
          },
          children: [Text(text.recoveryCodeSent), _backToSignIn],
        ),
      },
    );
    if (!adding) return page;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_entry == _EntryMode.signIn) {
          unawaited(_closeSwitcher());
        } else {
          _show(_EntryMode.signIn);
        }
      },
      child: page,
    );
  }

  Widget get _backToSignIn => TextButton(
    onPressed: () => _show(_EntryMode.signIn),
    child: Text(context.l10n.backToSignIn),
  );

  Widget _passwordPage({required bool recovery, bool needsPassword = true}) {
    final text = context.l10n;
    return AuthPage(
      title: recovery ? text.resetPassword : text.finishAccountSetup,
      actions: _signOutAction,
      child: AuthForm(
        key: ValueKey(
          recovery ? 'reset-password' : 'onboarding:$needsPassword',
        ),
        fields: recovery || needsPassword
            ? [
                AuthField(text.newPassword, AuthFieldKind.password),
                AuthField(text.confirmNewPassword, AuthFieldKind.password),
              ]
            : const [],
        onLanguageChanged: recovery ? null : _changeGuestLanguage,
        submitLabel: recovery ? text.resetPassword : text.activateAccount,
        onSubmit: (values, language) async {
          if (recovery || needsPassword) {
            if (passwordIssue(values, text) case final issue?) return issue;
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
  }

  @override
  Widget build(BuildContext context) {
    final page = _gatePage(context);
    final live = widget.liveUpdates;
    return live == null ? page : LiveRefresh(source: live, child: page);
  }

  Widget _gatePage(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeSemantics(
        excluding: _checking,
        child: IgnorePointer(ignoring: _checking, child: _routePage()),
      ),
      if (_checking)
        Material(
          child: Center(
            child: CircularProgressIndicator(
              semanticsLabel: context.l10n.sessionVerifying,
            ),
          ),
        ),
    ],
  );

  Widget _routePage() {
    final text = context.l10n;
    final route = _route;
    if (route == null) {
      return AuthPage(
        title: text.appTitle,
        actions: _failed
            ? _signOutAction
            : [LanguageMenu(onSelected: _changeGuestLanguage)],
        child: _failed
            ? Column(
                children: [
                  Text(text.sessionVerificationFailed),
                  TextButton(
                    onPressed: () => _checkSession(clearPrevious: true),
                    child: Text(text.tryAgain),
                  ),
                ],
              )
            : Center(
                child: CircularProgressIndicator(
                  semanticsLabel: text.sessionVerifying,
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
        title: text.accountUnavailable,
        actions: _signOutAction,
        child: Text(text.contactAdmin),
      );
    }
    if (identity.needsPassword) {
      return AuthPage(
        title: text.signInAgain,
        child: Column(
          children: [
            Text(text.signInWithPassword),
            FilledButton(onPressed: _signOut, child: Text(text.returnToSignIn)),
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
    switch (_switching) {
      case _Switching.add:
        return _entryPage(adding: true);
      case _Switching.choose:
        return SwitchAccountPage(
          repository: _repository,
          onSelected: _switchTo,
          onAddAccount: _addAccount,
          onClose: _closeSwitcher,
        );
      case _Switching.none:
        break;
    }
    final catalogBuilder = widget.catalogBuilder;
    void openCatalog() => setState(() => _catalogOpen = true);
    void closeCatalog() => setState(() => _catalogOpen = false);
    if (_catalogOpen && catalogBuilder != null) {
      final page = catalogBuilder(context, identity, closeCatalog);
      if (identity.role == AccountRole.admin) return page;
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) closeCatalog();
        },
        child: page,
      );
    }
    if (identity.role == AccountRole.admin) {
      final dashboardBuilder = widget.dashboardBuilder;
      if (_deadlineOwner case final owner? when dashboardBuilder != null) {
        return dashboardBuilder(
          context,
          identity,
          owner: owner,
          onClose: () => setState(() => _deadlineOwner = null),
        );
      }
      final adminData = widget.adminData;
      final accounts = AdminAccountsPage(
        key: ValueKey('admin:${identity.userId}'),
        repository: _repository,
        identity: identity,
        signOut: _signOut,
        onOpenCatalog: catalogBuilder == null
            ? null
            : adminData == null
            ? openCatalog
            : () => setState(() => _adminSection = AdminSection.categories),
        onOpenDeadlines: dashboardBuilder == null
            ? null
            : (owner) => setState(() => _deadlineOwner = owner),
        onSwitchAccount: _openSwitcher,
        onLanguageChanged: _saveLanguage,
        savingLanguage: _pendingLanguage != null,
      );
      if (adminData == null) return accounts;
      return AdminShell(
        key: ValueKey('admin-shell:${identity.userId}'),
        data: adminData,
        accounts: accounts,
        section: _adminSection,
        onSection: (section) => setState(() => _adminSection = section),
        catalog: catalogBuilder == null
            ? null
            : (close) => catalogBuilder(context, identity, close),
        ruleEditor: widget.ruleEditor,
      );
    }
    final profile = AccountPage(
      key: ValueKey('member:${identity.userId}'),
      repository: _repository,
      identity: identity,
      signOut: _signOut,
      onOpenCatalog: catalogBuilder == null ? null : openCatalog,
      onSwitchAccount: _openSwitcher,
      onLanguageChanged: _saveLanguage,
      savingLanguage: _pendingLanguage != null,
    );
    return widget.dashboardBuilder?.call(context, identity, profile: profile) ??
        profile;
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
  Widget build(BuildContext context) {
    final text = context.l10n;
    return AuthPage(
      title: text.verifyAdministrator,
      actions: widget.actions,
      child: FutureBuilder<List<String>>(
        future: _factors,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return TextButton(
              onPressed: () => setState(
                () => _factors = widget.repository.verifiedFactors(),
              ),
              child: Text(text.retryAuthenticators),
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
              submitLabel: text.setupAuthenticator,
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
                Text(text.setupTotpInstructions),
                const SizedBox(height: 12),
                SelectableText(setup.secret, textDirection: TextDirection.ltr),
                const SizedBox(height: 12),
              ] else if (factors.length > 1)
                DropdownButtonFormField<String>(
                  initialValue: _selected ?? factors.first,
                  decoration: InputDecoration(labelText: text.authenticator),
                  items: [
                    for (var i = 0; i < factors.length; i++)
                      DropdownMenuItem(
                        value: factors[i],
                        child: Text(text.authenticatorNumber(i + 1)),
                      ),
                  ],
                  onChanged: (value) => setState(() => _selected = value),
                ),
              AuthForm(
                key: const ValueKey('verify-totp'),
                fields: [AuthField(text.authenticatorCode, AuthFieldKind.code)],
                submitLabel: text.verifyCode,
                onSubmit: (values, _) async {
                  if (values.first.length != 6) {
                    return text.sixDigitCode;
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
}
