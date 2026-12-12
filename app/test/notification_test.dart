import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_detail.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';
import 'package:smart_deadline/notifications/notification_models.dart';
import 'package:smart_deadline/notifications/push_registration.dart';

const _deadlineId = '0d8f2f0e-5b8a-4c1b-9a47-2b0f86a4d0aa';

void main() {
  test('push data opens only a well-formed deadline route', () {
    expect(
      PushOpen.fromData({'route': 'deadline', 'deadline_id': _deadlineId})
          ?.deadlineId,
      _deadlineId,
    );
    expect(PushOpen.fromData({'route': 'deadline', 'deadline_id': 'x'}), null);
    expect(
      PushOpen.fromData({'route': 'other', 'deadline_id': _deadlineId}),
      null,
    );
  });

  test(
    'registration reads permission without prompting and binds the token',
    () async {
      final platform = _Platform(PushPermission.granted);
      final api = _Api();
      final registrar = PushRegistrar(
        platform: platform,
        store: _Store(),
        api: api,
      );

      expect(await registrar.sync(), PushPermission.granted);
      expect(platform.prompts, 0);
      expect(api.registrations.single, (
        'device-1',
        'proof-1',
        'token-1',
        true,
      ));

      platform.refresh.add('token-2');
      await Future<void>.delayed(Duration.zero);
      expect(api.registrations.last, ('device-1', 'proof-1', 'token-2', true));

      await registrar.signOut();
      expect(api.unregistered, ['device-1']);
      expect(platform.deletedTokens, 1);
    },
  );

  test(
    'denied permission registers the installation without a token',
    () async {
      final platform = _Platform(PushPermission.denied);
      final api = _Api();
      final registrar = PushRegistrar(
        platform: platform,
        store: _Store(),
        api: api,
      );
      expect(await registrar.sync(prompt: true), PushPermission.denied);
      expect(platform.prompts, 1);
      expect(api.registrations.single, ('device-1', 'proof-1', null, false));
    },
  );

  testWidgets(
    'notifications tab shows history, enables push and opens the deadline',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final platform = _Platform(PushPermission.notDetermined);
      final api = _Api();
      await tester.pumpWidget(_app(platform, api));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Notifications'));
      await tester.pumpAndSettle();
      expect(
        find.text('Phone reminders are off on this device.'),
        findsOneWidget,
      );
      expect(find.text('Urgent · Smart Deadline · Car'), findsOneWidget);
      expect(find.textContaining('Sent to your phone service'), findsOneWidget);
      expect(find.textContaining('Older date'), findsOneWidget);

      platform.permissionAfterPrompt = PushPermission.granted;
      await tester.tap(find.text('Turn on reminders'));
      await tester.pumpAndSettle();
      expect(platform.prompts, 1);
      expect(
        find.text('Phone reminders are on for this device.'),
        findsOneWidget,
      );
      expect(api.registrations.last.$3, 'token-1');

      await tester.tap(find.text('Urgent · Smart Deadline · Car'));
      await tester.pumpAndSettle();
      expect(find.byType(DeadlineDetailScreen), findsOneWidget);
    },
  );

  testWidgets(
    'a tapped push opens its deadline and a foreground push shows once',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final platform = _Platform(PushPermission.granted);
      await tester.pumpWidget(_app(platform, _Api()));
      await tester.pumpAndSettle();

      platform.foregroundController.add(
        const PushAlert(title: 'Urgent', body: 'Insurance expires today'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Urgent\nInsurance expires today'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();

      platform.openedController.add(const PushOpen(_deadlineId));
      await tester.pumpAndSettle();
      expect(find.byType(DeadlineDetailScreen), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      platform.openedController.add(
        const PushOpen('0d8f2f0e-5b8a-4c1b-9a47-2b0f86a4d0ff'),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('This deadline is no longer available.'),
        findsOneWidget,
      );
    },
  );
}

Widget _app(_Platform platform, _Api api) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: DeadlineDashboard(
    repository: _Repository(),
    profile: const SizedBox(),
    loadNotifications: ({ownerId, before}) async => [
      NotificationRecord(
        id: 'r1',
        deadlineId: _deadlineId,
        localDay: DateTime.utc(2029, 12, 9),
        scheduledAt: DateTime.utc(2029, 12, 9, 10),
        state: NotificationState.accepted,
        outdated: true,
        title: 'Urgent · Smart Deadline · Car',
        body: 'Vehicle insurance (Car) expires in 3 days, on 12/12/2029.',
        locale: 'en',
      ),
    ],
    push: PushRegistrar(platform: platform, store: _Store(), api: api),
  ),
);

class _Repository implements DeadlineRepository {
  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async =>
      DashboardSnapshot(
        today: DateTime.utc(2029, 12, 10),
        groups: [
          DashboardGroup(
            id: 'car',
            icon: 'car',
            names: const {'en': 'Car'},
            deadlines: [
              DashboardDeadline(
                id: _deadlineId,
                typeId: 'insurance',
                icon: null,
                names: const {'en': 'Vehicle insurance'},
                startDate: DateTime.utc(2029, 1, 1),
                endDate: DateTime.utc(2029, 12, 12),
                dateRevision: 1,
                writeVersion: 1,
                notes: null,
                amountMad: null,
                leadDays: 3,
              ),
            ],
          ),
        ],
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Platform implements PushPlatform {
  _Platform(this.current);

  PushPermission current;
  PushPermission? permissionAfterPrompt;
  int prompts = 0;
  int deletedTokens = 0;
  final refresh = StreamController<String>.broadcast();
  final openedController = StreamController<PushOpen>.broadcast();
  final foregroundController = StreamController<PushAlert>.broadcast();

  @override
  Future<PushPermission> permission() async => current;

  @override
  Future<PushPermission> requestPermission() async {
    prompts++;
    current = permissionAfterPrompt ?? current;
    return current;
  }

  @override
  Future<String?> token() async => 'token-1';

  @override
  Future<void> deleteToken() async => deletedTokens++;

  @override
  Stream<String> get tokenRefresh => refresh.stream;

  @override
  Stream<PushOpen> get opened => openedController.stream;

  @override
  Stream<PushAlert> get foreground => foregroundController.stream;

  @override
  Future<PushOpen?> initialOpen() async => null;
}

class _Store implements InstallationStore {
  @override
  Future<({String id, String proof})> read() async =>
      (id: 'device-1', proof: 'proof-1');
}

class _Api implements InstallationApi {
  final registrations = <(String, String, String?, bool)>[];
  final unregistered = <String>[];

  @override
  Future<void> register({
    required String installationId,
    required String proof,
    required String? token,
    required bool permissionGranted,
  }) async =>
      registrations.add((installationId, proof, token, permissionGranted));

  @override
  Future<void> unregister({
    required String installationId,
    required String proof,
  }) async => unregistered.add(installationId);
}
