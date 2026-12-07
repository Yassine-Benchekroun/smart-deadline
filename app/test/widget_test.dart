import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/app/smart_deadline_app.dart';
import 'package:smart_deadline/auth/auth_repository.dart';
import 'package:smart_deadline/main.dart' as app;

void main() {
  testWidgets('launches the Smart Deadline shell', (tester) async {
    await app.main();
    await tester.pumpAndSettle();

    expect(find.text('Smart Deadline'), findsOneWidget);
    expect(
      find.text('Authentication requires a configured Supabase project.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses the system dark theme', (tester) async {
    final platform = tester.binding.platformDispatcher;
    platform.platformBrightnessTestValue = Brightness.dark;
    addTearDown(platform.clearPlatformBrightnessTestValue);

    await app.main();
    await tester.pumpAndSettle();

    final title = tester.element(find.text('Smart Deadline'));
    expect(Theme.of(title).brightness, Brightness.dark);
  });

  testWidgets('an administrator must verify MFA before administration', (
    tester,
  ) async {
    final repository = _FixtureRepository(
      const SessionRoute(identity: _adminNeedingMfa),
    );
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    expect(find.text('Verify administrator'), findsOneWidget);
    expect(find.text('Account administration'), findsNothing);
    await tester.enterText(find.byType(TextFormField), '123456');
    await tester.tap(find.text('Verify code'));
    await tester.pumpAndSettle();

    expect(find.text('Account administration'), findsOneWidget);
    expect(find.text('Invite user'), findsOneWidget);
  });

  testWidgets(
    'invitation activation requires password and locale before account access',
    (tester) async {
      final repository = _FixtureRepository(const SessionRoute());
      await tester.pumpWidget(SmartDeadlineApp(repository: repository));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use an invitation code'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'member@example.test',
      );
      await tester.enterText(find.byType(TextFormField).at(1), '123456');
      await tester.tap(find.text('Verify invitation'));
      await tester.pumpAndSettle();

      expect(find.text('Finish account setup'), findsOneWidget);
      expect(find.text('My account'), findsNothing);
      await tester.enterText(find.byType(TextFormField).at(0), 'fixture123!');
      await tester.enterText(find.byType(TextFormField).at(1), 'different123!');
      await tester.tap(find.text('Activate account'));
      await tester.pumpAndSettle();
      expect(find.text('The passwords do not match.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(0), 'fixture123!');
      await tester.enterText(find.byType(TextFormField).at(1), 'fixture123!');
      await tester.tap(find.text('Activate account'));
      await tester.pumpAndSettle();

      expect(repository.savedLanguage, 'en');
      expect(find.text('My account'), findsOneWidget);
      expect(find.text('Account administration'), findsNothing);
    },
  );

  testWidgets('restored recovery sessions open only the password reset form', (
    tester,
  ) async {
    final repository = _FixtureRepository(
      const SessionRoute(passwordRecovery: true),
    );
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    expect(find.text('My account'), findsNothing);
    expect(find.text('Reset password'), findsNWidgets(2));
    await tester.enterText(find.byType(TextFormField).at(0), 'fixture123!');
    await tester.enterText(find.byType(TextFormField).at(1), 'fixture123!');
    await tester.tap(find.widgetWithText(FilledButton, 'Reset password'));
    await tester.pumpAndSettle();

    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('pending password-authenticated users can resume activation', (
    tester,
  ) async {
    final repository = _FixtureRepository(
      const SessionRoute(
        identity: AccountIdentity(
          userId: 'fixture-member',
          role: AccountRole.user,
          status: AccountStatus.pending,
          language: null,
          needsMfa: false,
          needsPassword: false,
        ),
      ),
    );
    await tester.pumpWidget(SmartDeadlineApp(repository: repository));
    await tester.pumpAndSettle();

    expect(find.text('Finish account setup'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    await tester.tap(find.text('Activate account'));
    await tester.pumpAndSettle();
    expect(repository.savedPassword, isNull);
    expect(find.text('My account'), findsOneWidget);
  });
}

const _adminNeedingMfa = AccountIdentity(
  userId: 'fixture-admin',
  role: AccountRole.admin,
  status: AccountStatus.active,
  language: 'en',
  needsMfa: true,
  needsPassword: false,
);

const _admin = AccountIdentity(
  userId: 'fixture-admin',
  role: AccountRole.admin,
  status: AccountStatus.active,
  language: 'en',
  needsMfa: false,
  needsPassword: false,
);

class _FixtureRepository implements AuthRepository {
  _FixtureRepository(this._route);

  SessionRoute _route;
  String? savedLanguage;
  String? savedPassword;

  @override
  Stream<void> get sessionChanges => const Stream.empty();

  @override
  Future<SessionRoute> readSession() async => _route;

  @override
  Future<List<String>> verifiedFactors() async => ['fixture-factor'];

  @override
  Future<void> verifyTotp(String factorId, String code) async {
    expect(factorId, 'fixture-factor');
    expect(code, '123456');
    _route = const SessionRoute(identity: _admin);
  }

  @override
  Future<List<AccountSummary>> listAccounts(String search) async => [];

  @override
  Future<List<LifecycleAction>> unfinishedActions() async => [];

  @override
  Future<void> acceptInvitation(String email, String code) async {
    expect(email, 'member@example.test');
    expect(code, '123456');
    _route = const SessionRoute(
      identity: AccountIdentity(
        userId: 'fixture-member',
        role: AccountRole.user,
        status: AccountStatus.pending,
        language: null,
        needsMfa: false,
      ),
    );
  }

  @override
  Future<void> completeOnboarding(String? password, String language) async {
    savedLanguage = language;
    savedPassword = password;
    _route = SessionRoute(
      identity: AccountIdentity(
        userId: 'fixture-member',
        role: AccountRole.user,
        status: AccountStatus.active,
        language: language,
        needsMfa: false,
        needsPassword: false,
      ),
    );
  }

  @override
  Future<void> completeRecovery(String password) async {
    _route = const SessionRoute();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
