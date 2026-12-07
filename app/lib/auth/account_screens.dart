import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import 'auth_form.dart';
import 'auth_repository.dart';

enum _AccountView { menu, name, password, remove }

class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.repository,
    required this.identity,
    required this.signOut,
    this.back,
  });

  final AuthRepository repository;
  final AccountIdentity identity;
  final VoidCallback signOut;
  final VoidCallback? back;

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
    child: const Text('Cancel'),
  );

  @override
  Widget build(BuildContext context) => AuthPage(
    title: 'My account',
    actions: [
      if (widget.back != null)
        TextButton(onPressed: widget.back, child: const Text('Accounts')),
      TextButton(onPressed: widget.signOut, child: const Text('Sign out')),
    ],
    child: switch (_view) {
      _AccountView.menu => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_message case final message?)
            Semantics(liveRegion: true, child: Text(message)),
          ListTile(
            title: const Text('Display name'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(_AccountView.name),
          ),
          ListTile(
            title: const Text('Change password'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(_AccountView.password),
          ),
          ListTile(
            title: const Text('Delete account'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(_AccountView.remove),
          ),
        ],
      ),
      _AccountView.name => AuthForm(
        key: const ValueKey('own-display-name'),
        fields: const [
          AuthField('Display name', AuthFieldKind.text, required: false),
        ],
        submitLabel: 'Save display name',
        onSubmit: (values, _) async {
          await widget.repository.updateAccountName(
            widget.identity.userId,
            values.first.trim(),
          );
          if (mounted) _open(_AccountView.menu, message: 'Display name saved.');
          return null;
        },
        children: [_cancel],
      ),
      _AccountView.password => AuthForm(
        key: const ValueKey('change-password'),
        fields: const [
          AuthField('New password', AuthFieldKind.password),
          AuthField('Confirm new password', AuthFieldKind.password),
          AuthField(
            'Email verification code',
            AuthFieldKind.code,
            required: false,
          ),
        ],
        secondaryLabel: 'Send verification code',
        onSecondary: () async {
          await widget.repository.sendPasswordChangeCode();
          return 'Verification code requested.';
        },
        submitLabel: 'Change password',
        onSubmit: (values, _) async {
          if (passwordIssue(values) case final issue?) return issue;
          await widget.repository.changePassword(values[0], values[2]);
          if (mounted) _open(_AccountView.menu, message: 'Password changed.');
          return null;
        },
        children: [_cancel],
      ),
      _AccountView.remove => AuthForm(
        key: const ValueKey('delete-own-account'),
        intro: const Text(
          'This permanently removes your account and its data. Type DELETE to confirm.',
        ),
        fields: const [AuthField('Confirmation', AuthFieldKind.text)],
        submitLabel: 'Permanently delete my account',
        onSubmit: (values, _) async {
          if (values.first.trim() != 'DELETE') return 'Type DELETE to confirm.';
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
                        ? 'Account deleted.'
                        : 'Account deletion requested.',
                  ),
                ),
              );
              widget.signOut();
            }
          } on FunctionException catch (error) {
            if (error.status == 403) {
              return 'Deletion was denied. Try again after a fresh sign-in, or contact your administrator.';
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

enum _AdminView { directory, invite, edit, confirm, ownAccount }

enum _ManageAccount { rename, deactivate, activate, delete }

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
  });

  final AuthRepository repository;
  final AccountIdentity identity;
  final VoidCallback signOut;

  @override
  State<AdminAccountsPage> createState() => _AdminAccountsPageState();
}

class _AdminAccountsPageState extends State<AdminAccountsPage> {
  final _search = TextEditingController();
  late Future<_Directory> _directory;
  var _view = _AdminView.directory;
  AccountSummary? _target;
  AccountOperation? _pending;
  LifecycleAction? _retry;
  String? _message;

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
        '${account.role == AccountRole.admin ? 'Administrator' : 'Regular user'} · ${account.status.name}',
      ].join('\n'),
    ),
    trailing: PopupMenuButton<_ManageAccount>(
      tooltip: 'Manage account',
      onSelected: (choice) => _manage(account, choice),
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: _ManageAccount.rename,
          child: Text('Edit display name'),
        ),
        if (account.id != widget.identity.userId) ...[
          if (account.status == AccountStatus.active ||
              account.status == AccountStatus.pending)
            const PopupMenuItem(
              value: _ManageAccount.deactivate,
              child: Text('Deactivate'),
            ),
          if (account.status == AccountStatus.deactivated)
            const PopupMenuItem(
              value: _ManageAccount.activate,
              child: Text('Activate'),
            ),
          if (account.status != AccountStatus.deleting)
            const PopupMenuItem(
              value: _ManageAccount.delete,
              child: Text('Delete account'),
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
          labelText: 'Search name, email, or account ID',
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            onPressed: _reload,
            tooltip: 'Search accounts',
            icon: const Icon(Icons.search),
          ),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: () => setState(() => _view = _AdminView.invite),
        child: const Text('Invite user'),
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
              child: const Text('Retry loading accounts'),
            );
          }
          final directory = snapshot.requireData;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (directory.accounts.isEmpty)
                const Text('No matching accounts.'),
              if (directory.accounts.length == 50)
                const Text(
                  'Showing 50 accounts. Narrow your search to see others.',
                ),
              ...directory.accounts.map(_accountTile),
              if (directory.operations.isNotEmpty) ...[
                const Divider(),
                Text(
                  'Unfinished account actions',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final action in directory.operations)
                  ListTile(
                    title: Text('${action.action} · ${action.state}'),
                    subtitle: Text(action.userId ?? action.id),
                    trailing: TextButton(
                      onPressed: () => setState(() {
                        _retry = action;
                        _pending = AccountOperation.retry;
                        _view = _AdminView.confirm;
                      }),
                      child: const Text('Retry'),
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
      TextButton(onPressed: _reload, child: const Text('Cancel'));

  Future<String?> _invite(List<String> values, String _) async {
    final operation = await widget.repository.accountAction(
      AccountOperation.invite,
      email: values.first.trim(),
    );
    if (mounted) {
      _reload(
        message: operation.completed
            ? 'Invitation sent.'
            : 'Invitation is pending. Check unfinished actions.',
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
            const Text(
              'This permanently removes the account and its data. Type DELETE to confirm.',
            ),
        ],
      ),
      fields: operation == AccountOperation.delete
          ? const [AuthField('Confirmation', AuthFieldKind.text)]
          : const [],
      submitLabel: switch (operation) {
        AccountOperation.activate => 'Confirm activation',
        AccountOperation.deactivate => 'Confirm deactivation',
        AccountOperation.delete => 'Permanently delete this account',
        _ => 'Retry account action',
      },
      onSubmit: (values, _) async {
        if (operation == AccountOperation.delete &&
            values.first.trim() != 'DELETE') {
          return 'Type DELETE to confirm.';
        }
        final result = await widget.repository.accountAction(
          operation,
          userId: operation == AccountOperation.retry ? null : target?.id,
          requestId: retry?.id,
        );
        if (mounted) {
          _reload(
            message: result.completed
                ? 'Account action completed.'
                : 'Account action is pending.',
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
      );
    }
    return AuthPage(
      title: 'Account administration',
      actions: [
        TextButton(
          onPressed: () => setState(() => _view = _AdminView.ownAccount),
          child: const Text('My account'),
        ),
        TextButton(onPressed: widget.signOut, child: const Text('Sign out')),
      ],
      child: switch (_view) {
        _AdminView.directory || _AdminView.ownAccount => _directoryPage(),
        _AdminView.invite => AuthForm(
          key: const ValueKey('invite-user'),
          fields: const [AuthField('Email address', AuthFieldKind.email)],
          submitLabel: 'Send invitation',
          onSubmit: _invite,
          children: [_cancel],
        ),
        _AdminView.edit => AuthForm(
          key: const ValueKey('rename-user'),
          fields: [
            AuthField(
              'Display name',
              AuthFieldKind.text,
              required: false,
              initial: _target!.name ?? '',
            ),
          ],
          submitLabel: 'Save display name',
          onSubmit: (values, _) async {
            await widget.repository.updateAccountName(
              _target!.id,
              values.first.trim(),
            );
            if (mounted) _reload(message: 'Display name saved.');
            return null;
          },
          children: [_cancel],
        ),
        _AdminView.confirm => _confirm(),
      },
    );
  }
}
