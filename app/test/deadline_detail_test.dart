import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/deadlines/deadline_detail.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';

void main() {
  testWidgets('renewal waits for the server to return the saved start date', (
    tester,
  ) async {
    final repository = _ControlledDeadlineRepository();
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DeadlineDetailScreen(
          repository: repository,
          deadline: DashboardDeadline(
            id: 'owned-slot',
            typeId: 'vehicle-insurance',
            icon: 'insurance',
            names: const {'en': 'Vehicle insurance'},
            startDate: DateTime.utc(2026, 1, 1),
            endDate: DateTime.utc(2029, 12, 12),
            dateRevision: 1,
            writeVersion: 2,
            notes: 'Policy renewal',
            amountMad: '900.00',
            leadDays: 3,
          ),
          today: DateTime.utc(2029, 12, 10),
          startEditing: true,
          onChanged: () => refreshes += 1,
        ),
      ),
    );
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('10/12/2029'), findsOneWidget);
    expect(find.text('12/12/2029'), findsOneWidget);

    final chooseDate = find.widgetWithText(
      OutlinedButton,
      'Choose an end date',
    );
    await tester.ensureVisible(chooseDate);
    await tester.tap(chooseDate);
    await tester.pumpAndSettle();
    final picker = find.byType(DatePickerDialog);
    expect(tester.widget<DatePickerDialog>(picker).lastDate.year, 9999);
    Navigator.of(tester.element(picker)).pop();
    await tester.pumpAndSettle();
    expect(repository.submitted, isNull);

    await tester.tap(chooseDate);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(picker)).pop(DateTime(2037, 12, 12));
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(repository.revision, 1);
    expect(repository.submitted, '2037-12-12');
    expect(find.text('Deadline saved.'), findsNothing);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    repository.response.complete(
      DeadlineSave(
        startDate: DateTime.utc(2029, 12, 11),
        endDate: DateTime.utc(2037, 12, 12),
        dateRevision: 2,
        writeVersion: 3,
        notes: 'Policy renewal',
        amountMad: '900.00',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Deadline saved.'), findsOneWidget);
    expect(find.text('11/12/2029'), findsOneWidget);
    expect(find.text('12/12/2037'), findsOneWidget);
    expect(refreshes, 1);
  });

  testWidgets('separate details editor saves metadata without changing dates', (
    tester,
  ) async {
    final repository = _MetadataRepository();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DeadlineDetailScreen(
          repository: repository,
          deadline: _metadataDeadline,
          today: DateTime.utc(2029, 12, 10),
          canEditDetails: true,
        ),
      ),
    );
    await tester.tap(
      find.widgetWithText(OutlinedButton, 'Edit notes and amount'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount (MAD)'),
      '٣٠٠٫٥٠',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Notes'),
      'Renewed online',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(repository.writeVersion, 8);
    expect(repository.notes, 'Renewed online');
    expect(repository.amountMad, '300.50');
    expect(find.text('Details saved.'), findsOneWidget);
    expect(find.text('01/01/2026'), findsOneWidget);
    expect(find.text('12/12/2029'), findsOneWidget);
    expect(find.text('Renewed online'), findsOneWidget);
  });
}

class _ControlledDeadlineRepository implements DeadlineRepository {
  final response = Completer<DeadlineSave>();
  String? submitted;
  int? revision;

  @override
  Future<DeadlineSave> setEndDate(DashboardDeadline item, DateTime endDate) {
    submitted = deadlineIsoDate(endDate);
    revision = item.dateRevision;
    return response.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _metadataDeadline = DashboardDeadline(
  id: 'admin-slot',
  typeId: 'vehicle-insurance',
  icon: 'insurance',
  names: const {'en': 'Vehicle insurance'},
  startDate: DateTime.utc(2026, 1, 1),
  endDate: DateTime.utc(2029, 12, 12),
  dateRevision: 1,
  writeVersion: 8,
  notes: null,
  amountMad: null,
  leadDays: 3,
);

class _MetadataRepository implements DeadlineRepository {
  String? notes;
  String? amountMad;
  int? writeVersion;

  @override
  Future<void> updateDetails(
    DashboardDeadline item, {
    required String? notes,
    required String? amountMad,
  }) async {
    writeVersion = item.writeVersion;
    this.notes = notes;
    this.amountMad = amountMad;
  }

  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async =>
      DashboardSnapshot(
        today: DateTime.utc(2029, 12, 10),
        groups: [
          DashboardGroup(
            id: 'vehicle',
            icon: 'car',
            names: const {'en': 'Vehicle'},
            deadlines: [
              _metadataDeadline.withSavedDates(
                DeadlineSave(
                  startDate: _metadataDeadline.startDate!,
                  endDate: _metadataDeadline.endDate!,
                  dateRevision: 1,
                  writeVersion: 9,
                  notes: notes,
                  amountMad: amountMad,
                ),
              ),
            ],
          ),
        ],
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
