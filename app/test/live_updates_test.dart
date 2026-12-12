import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';
import 'package:smart_deadline/sync/live_updates.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

void main() {
  test(
    'signals are coalesced and a rejoin after an interruption refreshes',
    () async {
      final signal = LiveSignal(
        coalesce: const Duration(milliseconds: 30),
        fallback: const Duration(milliseconds: 200),
      );
      var refreshes = 0;
      final subscription = signal.refreshes.listen((_) => refreshes++);
      Future<void> wait(int ms) => Future.delayed(Duration(milliseconds: ms));

      signal.connecting();
      signal.subscribed();
      expect(signal.state.value, LiveState.live);
      await wait(80);
      expect(refreshes, 0, reason: 'The first join needs no extra refresh');

      for (var i = 0; i < 5; i++) {
        signal.signal();
      }
      await wait(80);
      expect(refreshes, 1, reason: 'A burst of signals becomes one refresh');

      signal.interrupted();
      expect(signal.state.value, LiveState.interrupted);
      await wait(300);
      expect(
        refreshes,
        2,
        reason: 'Bounded fallback refresh while interrupted',
      );

      signal.subscribed();
      await wait(80);
      expect(refreshes, 3, reason: 'Signals sent while disconnected are lost');
      await wait(450);
      expect(refreshes, 3, reason: 'Fallback stops once live again');

      signal.interrupted();
      signal.stop();
      await wait(450);
      expect(refreshes, 3, reason: 'A stopped channel never refreshes');
      expect(signal.state.value, LiveState.idle);
      await subscription.cancel();
      signal.dispose();
    },
  );

  testWidgets('a live signal reloads the dashboard without manual refresh', (
    tester,
  ) async {
    final source = _Source();
    final repository = _Repository();
    await tester.pumpWidget(_app(repository, source));
    await tester.pumpAndSettle();
    expect(find.text('First document'), findsWidgets);

    repository.name = 'Renamed document';
    source.emit();
    await tester.pumpAndSettle();
    expect(find.text('Renamed document'), findsWidgets);
    expect(repository.reads, 2);
    await source.close();
  });

  testWidgets('offline reads keep the last data and say it is stale', (
    tester,
  ) async {
    final source = _Source();
    final repository = _Repository();
    await tester.pumpWidget(_app(repository, source));
    await tester.pumpAndSettle();

    repository.failure = const SocketException('offline');
    source.emit();
    await tester.pumpAndSettle();
    expect(find.text('First document'), findsWidgets);
    expect(find.text("You're offline"), findsOneWidget);
    expect(find.textContaining('Showing information from'), findsOneWidget);

    repository.failure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text("You're offline"), findsNothing);
    await source.close();
  });

  testWidgets('a refused read discards cached account data', (tester) async {
    final source = _Source();
    final repository = _Repository();
    await tester.pumpWidget(_app(repository, source));
    await tester.pumpAndSettle();

    repository.failure = const PostgrestException(
      message: 'denied',
      code: '42501',
    );
    source.emit();
    await tester.pumpAndSettle();
    expect(find.text('First document'), findsNothing);
    expect(find.text("You're offline"), findsNothing);
    expect(find.text('Could not load deadlines.'), findsOneWidget);
    await source.close();
  });
}

class _Source implements RefreshSource {
  final _controller = StreamController<void>.broadcast();
  final _state = ValueNotifier(LiveState.live);
  final watched = <String?>[];

  void emit() => _controller.add(null);

  Future<void> close() => _controller.close();

  @override
  Stream<void> get refreshes => _controller.stream;

  @override
  ValueListenable<LiveState> get state => _state;

  @override
  void watch(String? userId) => watched.add(userId);
}

Widget _app(DeadlineRepository repository, RefreshSource source) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: LiveRefresh(
    source: source,
    child: DeadlineDashboard(repository: repository, profile: const SizedBox()),
  ),
);

class _Repository implements DeadlineRepository {
  int reads = 0;
  String name = 'First document';
  Object? failure;

  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async {
    reads++;
    if (failure case final error?) throw error;
    return DashboardSnapshot(
      today: DateTime.utc(2029, 12, 10),
      groups: [
        DashboardGroup(
          id: 'car',
          icon: 'car',
          names: const {'en': 'My car'},
          deadlines: [
            DashboardDeadline(
              id: 'one',
              typeId: 'one',
              icon: null,
              names: {'en': name},
              startDate: DateTime.utc(2029, 12, 1),
              endDate: DateTime.utc(2029, 12, 11),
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
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
