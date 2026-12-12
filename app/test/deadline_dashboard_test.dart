import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_detail.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';

void main() {
  testWidgets(
    'regular dashboard keeps the details editor separate from renewal',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(740, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = _Repository();
      await tester.pumpWidget(_app(repository));
      await tester.pumpAndSettle();

      for (final count in [
        'Total 5',
        'Urgent 1',
        'Expired 1',
        'Valid 1',
        'Upcoming 1',
        'Unconfigured 1',
      ]) {
        expect(find.text(count), findsOneWidget);
      }
      expect(find.text('Needs attention'), findsOneWidget);
      final due = find.byKey(const ValueKey('due'));
      expect(
        find.descendant(of: due, matching: find.text('Due today')),
        findsOneWidget,
      );
      await tester.tap(find.descendant(of: due, matching: find.text('Renew')));
      await tester.pumpAndSettle();

      final detail = tester.widget<DeadlineDetailScreen>(
        find.byType(DeadlineDetailScreen),
      );
      expect(detail.startEditing, isTrue);
      expect(detail.today, DateTime.utc(2029, 12, 10));
      expect(find.text('Choose an end date'), findsOneWidget);
      expect(find.text('Edit notes and amount'), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(repository.writeAttempts, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Total 5'), findsOneWidget);

      await tester.tap(
        find.descendant(of: due, matching: find.text('Details')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(OutlinedButton, 'Edit notes and amount'),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Notes'), findsOneWidget);
      expect(
        find.widgetWithText(TextFormField, 'Amount (MAD)'),
        findsOneWidget,
      );
      expect(find.text('Choose an end date'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(repository.writeAttempts, 0);
    },
  );

  testWidgets('dashboard retries a failed read without exposing diagnostics', (
    tester,
  ) async {
    final repository = _Repository(failFirst: true);
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    expect(find.text('Could not load deadlines.'), findsOneWidget);
    expect(find.textContaining('internal diagnostic'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Total 5'), findsOneWidget);
    expect(repository.reads, 2);
  });
}

Widget _app(DeadlineRepository repository) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: DeadlineDashboard(repository: repository, profile: const SizedBox()),
);

class _Repository implements DeadlineRepository {
  _Repository({this.failFirst = false});
  final bool failFirst;
  int reads = 0;
  int writeAttempts = 0;

  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async {
    if (++reads == 1 && failFirst) throw StateError('internal diagnostic');
    return DashboardSnapshot(
      today: DateTime.utc(2029, 12, 10),
      groups: [
        DashboardGroup(
          id: 'car',
          icon: 'car',
          names: const {'en': 'My car'},
          deadlines: [
            _deadline('due', DateTime.utc(2029, 12, 10)),
            _deadline('late', DateTime.utc(2029, 12, 9)),
            _deadline('upcoming', DateTime.utc(2029, 12, 17)),
            _deadline('valid', DateTime.utc(2029, 12, 21)),
            _deadline('unconfigured', null),
          ],
        ),
      ],
    );
  }

  @override
  Future<DeadlineSave> setEndDate(
    DashboardDeadline item,
    DateTime endDate,
  ) async {
    writeAttempts++;
    throw StateError('Unexpected edit');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DashboardDeadline _deadline(String id, DateTime? endDate) => DashboardDeadline(
  id: id,
  typeId: id,
  icon: null,
  names: {'en': '$id document'},
  startDate: endDate == null ? null : DateTime.utc(2029, 12, 1),
  endDate: endDate,
  dateRevision: endDate == null ? 0 : 1,
  writeVersion: 1,
  notes: null,
  amountMad: null,
  leadDays: 3,
);
