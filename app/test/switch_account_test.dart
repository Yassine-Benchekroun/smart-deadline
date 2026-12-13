import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/app/smart_deadline_app.dart';
import 'package:smart_deadline/auth/auth_repository.dart';

const _admin = AccountIdentity(
  userId: 'admin',
  role: AccountRole.admin,
  status: AccountStatus.active,
  language: 'en',
  needsMfa: false,
  needsPassword: false,
);

const _member = AccountIdentity(
  userId: 'member',
  role: AccountRole.user,
  status: AccountStatus.active,
  language: 'en',
  needsMfa: false,
  needsPassword: false,
);

void main() {
  testWidgets('an administrator switches to an invited account', (
    tester,
  ) async {
    final repository = _SwitchRepository(_admin);
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('My account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch account'));
    await tester.pumpAndSettle();

    // No other account on the phone yet: the sign-in screen opens directly.
    expect(repository.kept, ['admin']);
    expect(find.text('Sign in with another account'), findsOneWidget);
    expect(find.text('Use an invitation code'), findsOneWidget);
    expect(find.text('Forgot password?'), findsNothing);

    await tester.tap(find.text('Use an invitation code'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'new@example.test',
    );
    await tester.enterText(find.byType(TextFormField).at(1), '123456');
    await tester.tap(find.text('Verify invitation'));
    await tester.pumpAndSettle();

    expect(find.text('Finish account setup'), findsOneWidget);
  });

  testWidgets('cancelling keeps the current account', (tester) async {
    final repository = _SwitchRepository(_admin);
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('My account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch account'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to my account'));
    await tester.pumpAndSettle();

    expect(repository.resumed, 1);
    expect(find.text('Account administration'), findsOneWidget);
  });

  testWidgets('a saved account opens without signing in again', (tester) async {
    final repository = _SwitchRepository(_member)
      ..saved['admin'] = const SavedAccount(
        userId: 'admin',
        email: 'owner@example.test',
        role: AccountRole.admin,
      );
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    expect(find.text('My account'), findsOneWidget);
    await tester.tap(find.text('Switch account'));
    await tester.pumpAndSettle();

    expect(find.text('owner@example.test'), findsOneWidget);
    expect(find.text('Administrator'), findsOneWidget);
    expect(find.text('Sign in with another account'), findsOneWidget);

    await tester.tap(find.text('owner@example.test'));
    await tester.pumpAndSettle();

    expect(repository.switchedTo, ['admin']);
    expect(find.text('Account administration'), findsOneWidget);
    expect(repository.saved.keys, ['member']);
  });

  testWidgets('a failed switch stays on the current account', (tester) async {
    final repository = _SwitchRepository(_member)
      ..failSwitch = true
      ..saved['admin'] = const SavedAccount(
        userId: 'admin',
        email: 'owner@example.test',
        role: AccountRole.admin,
      );
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Switch account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('owner@example.test'));
    await tester.pumpAndSettle();

    expect(find.text('That account needs to sign in again.'), findsOneWidget);
    expect(find.text('My account'), findsOneWidget);
  });

  testWidgets('the sign-in screen offers accounts saved on the phone', (
    tester,
  ) async {
    final repository = _SwitchRepository(null)
      ..saved['member'] = const SavedAccount(
        userId: 'member',
        email: 'member@example.test',
        role: AccountRole.user,
      );
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    expect(find.text('Accounts on this phone'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove from this phone'));
    await tester.pumpAndSettle();

    expect(repository.removed, ['member']);
    expect(find.text('member@example.test'), findsNothing);
  });
}

class _SwitchRepository implements AuthRepository {
  _SwitchRepository(this._identity);

  AccountIdentity? _identity;
  final saved = <String, SavedAccount>{};
  final kept = <String>[];
  final switchedTo = <String>[];
  final removed = <String>[];
  var resumed = 0;
  var failSwitch = false;

  @override
  Stream<void> get sessionChanges => const Stream.empty();

  @override
  Future<SessionRoute> readSession() async => SessionRoute(identity: _identity);

  @override
  Future<List<SavedAccount>> savedAccounts() async => [
    for (final account in saved.values)
      if (account.userId != _identity?.userId) account,
  ];

  @override
  Future<void> keepCurrentAccount() async {
    final identity = _identity;
    if (identity == null) return;
    kept.add(identity.userId);
    saved[identity.userId] = SavedAccount(
      userId: identity.userId,
      role: identity.role,
    );
  }

  @override
  Future<void> resumeCurrentAccount() async {
    resumed += 1;
    saved.remove(_identity?.userId);
  }

  @override
  Future<void> switchAccount(String userId) async {
    switchedTo.add(userId);
    if (failSwitch) {
      saved.remove(userId);
      throw const FormatException('expired');
    }
    await keepCurrentAccount();
    final target = saved.remove(userId)!;
    _identity = target.role == AccountRole.admin ? _admin : _member;
  }

  @override
  Future<void> removeSavedAccount(String userId) async {
    removed.add(userId);
    saved.remove(userId);
  }

  @override
  Future<void> acceptInvitation(String email, String code) async {
    _identity = const AccountIdentity(
      userId: 'new',
      role: AccountRole.user,
      status: AccountStatus.pending,
      language: null,
      needsMfa: false,
    );
  }

  @override
  Future<List<AccountSummary>> listAccounts(String search) async => [];

  @override
  Future<List<LifecycleAction>> unfinishedActions() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
