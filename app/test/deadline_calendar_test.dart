import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/deadlines/calendar_dates.dart';
import 'package:smart_deadline/deadlines/deadline_calendar.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';

void main() {
  test(
    'calendar arithmetic respects locale weeks, leap days, and date bounds',
    () {
      final leap = DateTime.utc(2028, 2, 29);
      expect(calendarGrid(leap, CalendarPeriod.month, 1).first.weekday, 1);
      expect(
        calendarGrid(leap, CalendarPeriod.week, 0).first,
        DateTime.utc(2028, 2, 27),
      );
      expect(
        moveCalendar(leap, CalendarPeriod.year, 1),
        DateTime.utc(2029, 2, 28),
      );
      expect(moveCalendar(calendarLast, CalendarPeriod.month, 1), isNull);
      expect(moveCalendar(calendarFirst, CalendarPeriod.day, -1), isNull);
      expect(
        moveCalendar(DateTime.utc(1, 1, 2), CalendarPeriod.week, -1),
        isNull,
      );
      expect(
        moveCalendar(DateTime.utc(9999, 12, 30), CalendarPeriod.week, 1),
        isNull,
      );
    },
  );

  testWidgets('calendar expands overflow and moves an event after renewal', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(640, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _CalendarRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Past inspection'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Past inspection, Expired'), findsOneWidget);
    expect(find.bySemanticsLabel('Insurance, Urgent'), findsOneWidget);
    semantics.dispose();
    expect(find.text('Unconfigured document'), findsNothing);
    expect(find.text('Permit'), findsNothing);
    await tester.tap(find.text('+1'));
    await tester.pumpAndSettle();
    expect(find.text('Permit'), findsOneWidget);
    expect(find.text('Past inspection'), findsNothing);

    await tester.tap(find.text('Permit'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Renew'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Choose an end date'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(DatePickerDialog)))
        .pop(DateTime(2029, 12, 11));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(repository.saved, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Permit'), findsNothing);
    expect(find.text('Insurance'), findsOneWidget);
    await tester.tap(find.byTooltip('Next period'));
    await tester.pumpAndSettle();
    expect(find.text('Permit'), findsOneWidget);
    expect(find.text('Insurance'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Arabic calendar mirrors cells and refreshes visible events automatically',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = _CalendarRepository();
      await tester.pumpWidget(_app(repository, const Locale('ar')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('التقويم'));
      await tester.pumpAndSettle();
      final old = find.byKey(ValueKey(DateTime.utc(2029, 12, 10)));
      final next = find.byKey(ValueKey(DateTime.utc(2029, 12, 11)));
      expect(Directionality.of(tester.element(old)), TextDirection.rtl);
      expect(tester.getCenter(old).dx, greaterThan(tester.getCenter(next).dx));
      final insurance = find.text('التأمين');
      expect(find.descendant(of: old, matching: insurance), findsOneWidget);
      await repository.setEndDate(
        repository.items.first,
        DateTime.utc(2029, 12, 11),
      );
      await tester.pump(const Duration(seconds: 61));
      await tester.pumpAndSettle();
      expect(find.descendant(of: old, matching: insurance), findsNothing);
      expect(find.descendant(of: next, matching: insurance), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'أسبوع'));
      await tester.pumpAndSettle();
      expect(insurance, findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'سنة'));
      await tester.pumpAndSettle();
      expect(insurance, findsNothing);
      await tester.tap(find.text('اختيار الشهر والسنة'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '٢٠٣٧');
      await tester.tap(find.text('الانتقال إلى التاريخ'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(DateTime.utc(2037, 12, 1))), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('category, type, and status filters combine', (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(_CalendarRepository()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Home bill'), findsOneWidget);
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();

    Future<void> pick<T>(String label, String option) async {
      await tester.tap(find.widgetWithText(DropdownButtonFormField<T>, label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    final expiredDay = find.byKey(ValueKey(DateTime.utc(2029, 12, 9)));
    final expired = find.descendant(
      of: expiredDay,
      matching: find.text('Past inspection'),
    );
    await pick<String>('Category', 'My car');
    expect(find.text('Home bill'), findsNothing);
    await pick<String>('Deadline type', 'Past inspection');
    expect(find.text('Insurance'), findsNothing);
    expect(expired, findsOneWidget);
    await pick<CalendarStatus>('Status', 'Urgent');
    expect(expired, findsNothing);
    await pick<CalendarStatus>('Status', 'Urgent or expired');
    expect(expired, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Widget _app(
  DeadlineRepository repository, [
  Locale locale = const Locale('en'),
]) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: DeadlineDashboard(repository: repository, profile: const SizedBox()),
);

class _CalendarRepository implements DeadlineRepository {
  final items = [
    _item('insurance', 'Insurance', 'التأمين', 10),
    _item('tax', 'Vehicle tax', 'ضريبة المركبة', 10),
    _item('permit', 'Permit', 'الرخصة', 10),
    _item('inspection', 'Past inspection', 'الفحص السابق', 9),
    _item('other', 'Unconfigured document', 'مستند غير محدد', null),
  ];
  int saved = 0;

  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async =>
      DashboardSnapshot(
        today: DateTime.utc(2029, 12, 10),
        groups: [
          DashboardGroup(
            id: 'car',
            icon: 'car',
            names: const {'en': 'My car', 'ar': 'سيارتي'},
            deadlines: List.of(items),
          ),
          DashboardGroup(
            id: 'home',
            icon: 'home',
            names: const {'en': 'My home', 'ar': 'منزلي'},
            deadlines: [_item('bill', 'Home bill', 'فاتورة المنزل', 11)],
          ),
        ],
      );

  @override
  Future<DeadlineSave> setEndDate(DashboardDeadline item, DateTime end) async {
    saved++;
    final result = DeadlineSave(
      startDate: DateTime.utc(2029, 12, 10),
      endDate: DateTime.utc(end.year, end.month, end.day),
      dateRevision: item.dateRevision + 1,
      writeVersion: item.writeVersion + 1,
    );
    items[items.indexWhere((entry) => entry.id == item.id)] = item
        .withSavedDates(result);
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DashboardDeadline _item(String id, String name, String arabic, int? day) =>
    DashboardDeadline(
      id: id,
      typeId: id,
      icon: null,
      names: {'en': name, 'ar': arabic},
      startDate: day == null ? null : DateTime.utc(2029, 12, 1),
      endDate: day == null ? null : DateTime.utc(2029, 12, day),
      dateRevision: day == null ? 0 : 1,
      writeVersion: 1,
      notes: null,
      amountMad: null,
      leadDays: 3,
    );
