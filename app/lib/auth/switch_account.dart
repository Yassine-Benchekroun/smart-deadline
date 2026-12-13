import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'auth_form.dart';
import 'auth_repository.dart';

/// Lists the other accounts that stay signed in on this phone.
class SavedAccountsList extends StatefulWidget {
  const SavedAccountsList({
    super.key,
    required this.repository,
    required this.onSelected,
    this.showTitle = true,
  });

  final AuthRepository repository;
  final ValueChanged<String> onSelected;
  final bool showTitle;

  @override
  State<SavedAccountsList> createState() => _SavedAccountsListState();
}

class _SavedAccountsListState extends State<SavedAccountsList> {
  late Future<List<SavedAccount>> _accounts;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _accounts = _load();
  }

  // Saved accounts are a convenience: any failure shows none.
  Future<List<SavedAccount>> _load() =>
      Future.sync(widget.repository.savedAccounts)
          .catchError((Object _) => <SavedAccount>[]);

  Future<void> _remove(String userId) async {
    setState(() => _busy = true);
    try {
      await widget.repository.removeSavedAccount(userId);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _accounts = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return FutureBuilder<List<SavedAccount>>(
      future: _accounts,
      builder: (context, snapshot) {
        final accounts = snapshot.data ?? const <SavedAccount>[];
        if (accounts.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showTitle)
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 4),
                child: Text(
                  text.accountsOnDevice,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            for (final account in accounts)
              ListTile(
                key: ValueKey('saved-account:${account.userId}'),
                enabled: !_busy,
                leading: Icon(
                  account.role == AccountRole.admin
                      ? Icons.admin_panel_settings_outlined
                      : Icons.person_outline,
                ),
                title: Text(
                  account.email ?? text.savedAccountUnknown,
                  textDirection: account.email == null
                      ? null
                      : TextDirection.ltr,
                ),
                subtitle: Text(
                  account.role == AccountRole.admin
                      ? text.administrator
                      : text.regularUser,
                ),
                onTap: () => widget.onSelected(account.userId),
                trailing: IconButton(
                  tooltip: text.removeSavedAccount,
                  icon: const Icon(Icons.close),
                  onPressed: _busy ? null : () => _remove(account.userId),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Settings > Switch account: pick a saved account or sign in with another.
class SwitchAccountPage extends StatelessWidget {
  const SwitchAccountPage({
    super.key,
    required this.repository,
    required this.onSelected,
    required this.onAddAccount,
    required this.onClose,
  });

  final AuthRepository repository;
  final ValueChanged<String> onSelected;
  final VoidCallback onAddAccount;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onClose();
      },
      child: AuthPage(
        title: text.switchAccount,
        actions: [
          IconButton(
            onPressed: onClose,
            tooltip: text.backToCurrentAccount,
            icon: const Icon(Icons.close),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text.switchAccountIntro),
            SavedAccountsList(
              repository: repository,
              onSelected: onSelected,
              showTitle: false,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAddAccount,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: Text(text.addAnotherAccount),
            ),
          ],
        ),
      ),
    );
  }
}
