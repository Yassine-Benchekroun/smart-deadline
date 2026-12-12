import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/admin/admin_data.dart';
import 'package:smart_deadline/admin/admin_screens.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';
import 'package:smart_deadline/notifications/notification_models.dart';
import 'package:smart_deadline/sync/live_updates.dart';

void main() {
  testWidgets('overview shows server counts and opens activity', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = _Data();
    final live = _Source();
    await tester.pumpWidget(_app(data, live));
    await tester.pumpAndSettle();

    expect(find.text('3 of 4'), findsOneWidget);
    expect(find.text('Urgent deadlines'), findsOneWidget);
    expect(find.text('Failed reminders (7 days)'), findsOneWidget);
    expect(find.text('Default reminder rule'), findsOneWidget);

    data.overviewValue = _overview(active: 4);
    live.emit();
    await tester.pumpAndSettle();
    expect(find.text('4 of 4'), findsOneWidget, reason: 'Live refresh');

    await tester.tap(find.text('Failed reminders (7 days)'));
    await tester.pumpAndSettle();
    expect(find.text('Vehicle insurance'), findsOneWidget);
    expect(
      find.textContaining('Sending could not be confirmed'),
      findsOneWidget,
    );
    expect(find.textContaining('Reason: timeout'), findsOneWidget);

    await tester.tap(find.text('Audit log'));
    await tester.pumpAndSettle();
    expect(find.text('Reminder rule saved · Car 1'), findsOneWidget);
    expect(find.text('Category saved · Car 1'), findsWidgets);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(data.auditCursors.last?.id, 'audit-29');

    await tester.tap(find.text('Reminder rule saved · Car 1'));
    await tester.pumpAndSettle();
    expect(find.text('lead_days: 3 → 5'), findsOneWidget);
  });

  testWidgets('the default rule opens from the overview', (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(_Data(), _Source()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default reminder rule'));
    await tester.pumpAndSettle();
    expect(find.text('Rule editor'), findsOneWidget);
  });

  testWidgets('administration is translated and right-to-left in Arabic', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(_Data(), _Source(), locale: 'ar'));
    await tester.pumpAndSettle();
    expect(find.text('نظرة عامة'), findsWidgets);
    expect(find.text('مواعيد عاجلة'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('مواعيد عاجلة'))),
      TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('النشاط'));
    await tester.pumpAndSettle();
    expect(find.text('مشكلات التذكير'), findsOneWidget);
    expect(find.text('التأمين على السيارة'), findsOneWidget);
  });
}

Widget _app(AdminData data, RefreshSource live, {String locale = 'en'}) =>
    MaterialApp(
      locale: Locale(locale),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: LiveRefresh(
        source: live,
        child: _Shell(data: data),
      ),
    );

class _Shell extends StatefulWidget {
  const _Shell({required this.data});

  final AdminData data;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  var _section = AdminSection.overview;

  @override
  Widget build(BuildContext context) => AdminShell(
    data: widget.data,
    accounts: const Text('Accounts page'),
    section: _section,
    onSection: (section) => setState(() => _section = section),
    ruleEditor: (_) => const Scaffold(body: Text('Rule editor')),
  );
}

AdminOverview _overview({int active = 3}) => AdminOverview(
  usersTotal: 4,
  usersActive: active,
  usersPending: 1,
  usersDeactivated: 0,
  categoriesPublished: 2,
  deadlinesConfigured: 5,
  deadlinesUrgent: 1,
  deadlinesExpired: 1,
  remindersSent: 9,
  remindersFailed: 1,
  remindersUncertain: 1,
  remindersWaiting: 0,
  devices: 2,
);

class _Data implements AdminData {
  AdminOverview overviewValue = _overview();
  final auditCursors = <AuditEntry?>[];

  @override
  Future<AdminOverview> overview() async => overviewValue;

  @override
  Future<List<ReminderProblem>> problems({DateTime? before}) async => [
    ReminderProblem(
      id: 'p1',
      account: 'bob@example.test',
      typeNames: const {'en': 'Vehicle insurance', 'ar': 'التأمين على السيارة'},
      localDay: DateTime.utc(2029, 12, 9),
      scheduledAt: DateTime.utc(2029, 12, 9, 10),
      state: NotificationState.uncertain,
      outcome: 'timeout',
    ),
  ];

  @override
  Future<List<AuditEntry>> audit({AuditEntry? after}) async {
    auditCursors.add(after);
    if (after != null) return [];
    return [
      AuditEntry(
        id: 'rule',
        action: 'notification.rule_saved',
        createdAt: DateTime.utc(2029, 12, 9, 12),
        targetType: 'notification_rule',
        actor: 'admin@example.test',
        target: 'Car 1',
        before: const {'lead_days': 3},
        after: const {'lead_days': 5},
      ),
      for (var i = 1; i < 30; i++)
        AuditEntry(
          id: 'audit-$i',
          action: 'catalog.template_saved',
          createdAt: DateTime.utc(2029, 12, 9, 11, 60 - i),
          targetType: 'category_template',
          target: 'Car 1',
        ),
    ];
  }
}

class _Source implements RefreshSource {
  final _controller = StreamController<void>.broadcast();

  void emit() => _controller.add(null);

  @override
  Stream<void> get refreshes => _controller.stream;

  @override
  ValueListenable<LiveState> get state => ValueNotifier(LiveState.live);

  @override
  void watch(String? userId) {}
}
