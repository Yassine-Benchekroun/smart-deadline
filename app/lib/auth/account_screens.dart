import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';
import '../sync/live_updates.dart';
import '../theme/appearance_settings.dart';
import '../theme/warm_widgets.dart';
import '../update/updates_page.dart';
import 'auth_form.dart';
import 'auth_repository.dart';

enum _AccountView { menu, name, password, remove }

class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.repository,
    required this.identity,
    required this.signOut,
    required this.onLanguageChanged,
    required this.savingLanguage,
    this.back,
    this.onOpenCatalog,
    this.onSwitchAccount,
  });

  final AuthRepository repository;
  final AccountIdentity identity;
  final VoidCallback signOut;
  final ValueChanged<String> onLanguageChanged;
  final bool savingLanguage;
  final VoidCallback? back;
  final VoidCallback? onOpenCatalog;
  final VoidCallback? onSwitchAccount;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  var _view = _AccountView.menu;
  String? _message;

  void _open(_AccountView view, {String? message}) => setState(() {
    _view = view;
    _message = message;
  });

  Widget get _cancel => TextButton(
    onPressed: () => _open(_AccountView.menu),
    child: Text(context.l10n.cancel),
  );

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return AuthPage(
      title: text.myAccount,
      actions: [
        if (widget.back != null)
          IconButton(
            onPressed: widget.back,
            tooltip: text.accounts,
            icon: const Icon(Icons.people_outline),
          ),
        IconButton(
          onPressed: widget.signOut,
          tooltip: text.signOut,
          icon: const Icon(Icons.logout),
        ),
      ],
      child: switch (_view) {
        _AccountView.menu => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_message case final message?)
              Semantics(liveRegion: true, child: Text(message)),
            if (widget.onOpenCatalog case final openCatalog?)
              ListTile(
                leading: const WarmIconBadge(
                  icon: Icons.category_outlined,
                  size: 38,
                  iconSize: 19,
                ),
                title: Text(text.catalogTitle),
                subtitle: Text(text.catalogSettingsSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: openCatalog,
              ),
            const SizedBox(height: 8),
            LanguagePicker(
              onChanged: widget.savingLanguage
                  ? null
                  : (language) {
                      setState(() => _message = null);
                      widget.onLanguageChanged(language);
                    },
            ),
            if (widget.savingLanguage)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(
                  semanticsLabel: text.savingLanguage,
                ),
              ),
            const AppearanceControls(),
            const Divider(height: 24),
            ListTile(
              leading: const WarmIconBadge(
                icon: Icons.badge_outlined,
                size: 38,
                iconSize: 19,
              ),
              title: Text(text.displayName),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(_AccountView.name),
            ),
            ListTile(
              leading: const WarmIconBadge(
                icon: Icons.lock_outline,
                size: 38,
                iconSize: 19,
              ),
              title: Text(text.changePassword),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(_AccountView.password),
            ),
            ListTile(
              leading: WarmIconBadge(
                icon: Icons.delete_outline,
                size: 38,
                iconSize: 19,
                foreground: Theme.of(context).colorScheme.error,
                background: Theme.of(context).colorScheme.errorContainer,
              ),
              title: Text(text.deleteAccount),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(_AccountView.remove),
            ),
            const UpdatesTile(),
            if (widget.onSwitchAccount case final switchAccount?)
              ListTile(
                key: const ValueKey('switch-account'),
                leading: const WarmIconBadge(
                  icon: Icons.switch_account_outlined,
                  size: 38,
                  iconSize: 19,
                ),
                title: Text(text.switchAccount),
                trailing: const Icon(Icons.chevron_right),
                onTap: switchAccount,
              ),
          ],
        ),
        _AccountView.name => AuthForm(
          key: const ValueKey('own-display-name'),
          fields: [
            AuthField(text.displayName, AuthFieldKind.text, required: false),
          ],
          submitLabel: text.saveDisplayName,
          onSubmit: (values, _) async {
            await widget.repository.updateAccountName(
              widget.identity.userId,
              values.first.trim(),
            );
            if (mounted) {
              _open(
                _AccountView.menu,
                message: this.context.l10n.displayNameSaved,
              );
            }
            return null;
          },
          children: [_cancel],
        ),
        _AccountView.password => AuthForm(
          key: const ValueKey('change-password'),
          fields: [
            AuthField(text.newPassword, AuthFieldKind.password),
            AuthField(text.confirmNewPassword, AuthFieldKind.password),
            AuthField(
              text.emailVerificationCode,
              AuthFieldKind.code,
              required: false,
            ),
          ],
          secondaryLabel: text.sendVerificationCode,
          onSecondary: () async {
            await widget.repository.sendPasswordChangeCode();
            return text.verificationCodeRequested;
          },
          submitLabel: text.changePassword,
          onSubmit: (values, _) async {
            if (passwordIssue(values, text) case final issue?) return issue;
            await widget.repository.changePassword(values[0], values[2]);
            if (mounted) {
              _open(
                _AccountView.menu,
                message: this.context.l10n.passwordChanged,
              );
            }
            return null;
          },
          children: [_cancel],
        ),
        _AccountView.remove => AuthForm(
          key: const ValueKey('delete-own-account'),
          intro: Text(text.ownDeletionWarning),
          fields: [AuthField(text.confirmation, AuthFieldKind.text)],
          submitLabel: text.permanentlyDeleteMine,
          onSubmit: (values, _) async {
            if (values.first.trim() != 'DELETE') return text.deleteConfirmation;
            try {
              final operation = await widget.repository.accountAction(
                AccountOperation.delete,
                userId: widget.identity.userId,
              );
              if (mounted) {
                ScaffoldMessenger.of(this.context).showSnackBar(
                  SnackBar(
                    content: Text(
                      operation.completed
                          ? text.accountDeleted
                          : text.accountDeletionRequested,
                    ),
                  ),
                );
                widget.signOut();
              }
            } on FunctionException catch (error) {
              if (error.status == 403) {
                return text.accountDeletionDenied;
              }
              rethrow;
            }
            return null;
          },
          children: [_cancel],
        ),
      },
    );
  }
}

enum _AdminView { directory, invite, edit, confirm, ownAccount }

enum _ManageAccount { rename, deactivate, activate, delete, deadlines }

class _Directory {
  const _Directory(this.accounts, this.operations);

  final List<AccountSummary> accounts;
  final List<LifecycleAction> operations;
}

class AdminAccountsPage extends StatefulWidget {
  const AdminAccountsPage({
    super.key,
    required this.repository,
    required this.identity,
    required this.signOut,
    required this.onLanguageChanged,
    required this.savingLanguage,
    this.onOpenCatalog,
    this.onOpenDeadlines,
    this.onSwitchAccount,
  });

  final AuthRepository repository;
  final AccountIdentity identity;
  final VoidCallback signOut;
  final ValueChanged<String> onLanguageChanged;
  final bool savingLanguage;
  final VoidCallback? onOpenCatalog;
  final ValueChanged<AccountSummary>? onOpenDeadlines;
  final VoidCallback? onSwitchAccount;

  @override
  State<AdminAccountsPage> createState() => _AdminAccountsPageState();
}

class _AdminAccountsPageState extends State<AdminAccountsPage>
    with LiveRefreshListener {
  final _search = TextEditingController();
  late Future<_Directory> _directory;
  var _view = _AdminView.directory;
  AccountSummary? _target;
  AccountOperation? _pending;
  LifecycleAction? _retry;
  String? _message;

  AppLocalizations get _text => context.l10n;

  @override
  void initState() {
    super.initState();
    _directory = _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // Live changes refresh the directory only, never an open form.
  @override
  void onLiveRefresh() {
    if (_view == _AdminView.directory && _pending == null) {
      setState(() => _directory = _load());
    }
  }

  Future<_Directory> _load() async {
    final accounts = await widget.repository.listAccounts(_search.text);
    final operations = await widget.repository.unfinishedActions();
    return _Directory(accounts, operations);
  }

  void _reload({String? message}) => setState(() {
    _view = _AdminView.directory;
    _message = message;
    _target = null;
    _pending = null;
    _retry = null;
    _directory = _load();
  });

  String _summary(AccountSummary account) =>
      account.name ?? account.email ?? account.id;

  void _manage(AccountSummary account, _ManageAccount choice) {
    if (choice == _ManageAccount.deadlines) {
      widget.onOpenDeadlines?.call(account);
      return;
    }
    setState(() {
      _target = account;
      _retry = null;
      if (choice == _ManageAccount.rename) {
        _view = _AdminView.edit;
      } else {
        _pending = AccountOperation.values.byName(choice.name);
        _view = _AdminView.confirm;
      }
    });
  }

  Widget _accountTile(AccountSummary account) => ListTile(
    title: Text(_summary(account)),
    subtitle: Text(
      [
        if (account.email != null &&
            account.email != account.name &&
            account.name != null)
          account.email!,
        '${account.role == AccountRole.admin ? _text.administrator : _text.regularUser} · ${_accountStatus(account.status)}',
      ].join('\n'),
    ),
    trailing: PopupMenuButton<_ManageAccount>(
      tooltip: _text.manageAccount,
      onSelected: (choice) => _manage(account, choice),
      itemBuilder: (context) => [
        if (widget.onOpenDeadlines != null &&
            (account.status == AccountStatus.active ||
                account.status == AccountStatus.deactivated))
          PopupMenuItem(
            value: _ManageAccount.deadlines,
            child: Text(_text.dashboardTitle),
          ),
        PopupMenuItem(
          value: _ManageAccount.rename,
          child: Text(_text.editDisplayName),
        ),
        if (account.id != widget.identity.userId) ...[
          if (account.status == AccountStatus.active ||
              account.status == AccountStatus.pending)
            PopupMenuItem(
              value: _ManageAccount.deactivate,
              child: Text(_text.deactivate),
            ),
          if (account.status == AccountStatus.deactivated)
            PopupMenuItem(
              value: _ManageAccount.activate,
              child: Text(_text.activate),
            ),
          if (account.status != AccountStatus.deleting)
            PopupMenuItem(
              value: _ManageAccount.delete,
              child: Text(_text.deleteAccount),
            ),
        ],
      ],
    ),
  );

  Widget _directoryPage() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _search,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _reload(),
        decoration: InputDecoration(
          labelText: _text.searchAccountHint,
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            onPressed: _reload,
            tooltip: _text.searchAccounts,
            icon: const Icon(Icons.search),
          ),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: () => setState(() => _view = _AdminView.invite),
        child: Text(_text.inviteUser),
      ),
      if (widget.onOpenCatalog case final openCatalog?)
        OutlinedButton.icon(
          onPressed: openCatalog,
          icon: const Icon(Icons.category_outlined),
          label: Text(_text.catalogTitle),
        ),
      if (_message case final message?)
        Semantics(liveRegion: true, child: Text(message)),
      FutureBuilder<_Directory>(
        future: _directory,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return TextButton(
              onPressed: _reload,
              child: Text(_text.retryAccounts),
            );
          }
          final directory = snapshot.requireData;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (directory.accounts.isEmpty) Text(_text.noMatchingAccounts),
              if (directory.accounts.length == 50)
                Text(_text.accountSearchLimit(directory.accounts.length)),
              ...directory.accounts.map(_accountTile),
              if (directory.operations.isNotEmpty) ...[
                const Divider(),
                Text(
                  _text.unfinishedAccountActions,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final action in directory.operations)
                  ListTile(
                    title: Text(
                      '${_actionType(action.action)} · ${_actionStatus(action.state)}',
                    ),
                    subtitle: Text(action.userId ?? action.id),
                    trailing: TextButton(
                      onPressed: () => setState(() {
                        _retry = action;
                        _pending = AccountOperation.retry;
                        _view = _AdminView.confirm;
                      }),
                      child: Text(_text.retry),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    ],
  );

  Widget get _cancel =>
      TextButton(onPressed: _reload, child: Text(_text.cancel));

  String _accountStatus(AccountStatus status) => switch (status) {
    AccountStatus.pending => _text.statusPending,
    AccountStatus.active => _text.statusActive,
    AccountStatus.deactivated => _text.statusDeactivated,
    AccountStatus.deleting => _text.statusDeleting,
  };

  String _actionType(String action) => switch (action) {
    'invite' => _text.inviteUser,
    'activate' => _text.activate,
    'deactivate' => _text.deactivate,
    'delete' => _text.deleteAccount,
    _ => _text.manageAccount,
  };

  String _actionStatus(String status) => switch (status) {
    'pending' => _text.statusPending,
    'running' => _text.statusProcessing,
    'done' || 'completed' => _text.statusCompleted,
    _ => _text.statusFailed,
  };

  Future<String?> _invite(List<String> values, String _) async {
    final operation = await widget.repository.accountAction(
      AccountOperation.invite,
      email: values.first.trim(),
    );
    if (mounted) {
      _reload(
        message: operation.completed
            ? _text.invitationSent
            : _text.invitationPending,
      );
    }
    return null;
  }

  Widget _confirm() {
    final operation = _pending!;
    final target = _target;
    final retry = _retry;
    return AuthForm(
      key: ValueKey(operation),
      intro: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (target != null) Text(_summary(target)),
          if (operation == AccountOperation.delete)
            Text(_text.accountDeletionWarning),
        ],
      ),
      fields: operation == AccountOperation.delete
          ? [AuthField(_text.confirmation, AuthFieldKind.text)]
          : const [],
      submitLabel: switch (operation) {
        AccountOperation.activate => _text.confirmActivation,
        AccountOperation.deactivate => _text.confirmDeactivation,
        AccountOperation.delete => _text.permanentlyDeleteAccount,
        _ => _text.retryAccountAction,
      },
      onSubmit: (values, _) async {
        if (operation == AccountOperation.delete &&
            values.first.trim() != 'DELETE') {
          return _text.deleteConfirmation;
        }
        final result = await widget.repository.accountAction(
          operation,
          userId: operation == AccountOperation.retry ? null : target?.id,
          requestId: retry?.id,
        );
        if (mounted) {
          _reload(
            message: result.completed
                ? _text.accountActionCompleted
                : _text.accountActionPending,
          );
        }
        return null;
      },
      children: [_cancel],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_view == _AdminView.ownAccount) {
      return AccountPage(
        repository: widget.repository,
        identity: widget.identity,
        signOut: widget.signOut,
        back: _reload,
        onSwitchAccount: widget.onSwitchAccount,
        onLanguageChanged: widget.onLanguageChanged,
        savingLanguage: widget.savingLanguage,
      );
    }
    return AuthPage(
      title: _text.accountAdministration,
      actions: [
        IconButton(
          onPressed: () => setState(() => _view = _AdminView.ownAccount),
          tooltip: _text.myAccount,
          icon: const Icon(Icons.person_outline),
        ),
        IconButton(
          onPressed: widget.signOut,
          tooltip: _text.signOut,
          icon: const Icon(Icons.logout),
        ),
      ],
      child: switch (_view) {
        _AdminView.directory || _AdminView.ownAccount => _directoryPage(),
        _AdminView.invite => AuthForm(
          key: const ValueKey('invite-user'),
          fields: [AuthField(_text.emailAddress, AuthFieldKind.email)],
          submitLabel: _text.sendInvitation,
          onSubmit: _invite,
          children: [_cancel],
        ),
        _AdminView.edit => AuthForm(
          key: const ValueKey('rename-user'),
          fields: [
            AuthField(
              _text.displayName,
              AuthFieldKind.text,
              required: false,
              initial: _target!.name ?? '',
            ),
          ],
          submitLabel: _text.saveDisplayName,
          onSubmit: (values, _) async {
            await widget.repository.updateAccountName(
              _target!.id,
              values.first.trim(),
            );
            if (mounted) _reload(message: _text.displayNameSaved);
            return null;
          },
          children: [_cancel],
        ),
        _AdminView.confirm => _confirm(),
      },
    );
  }
}
