import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';

void main() {
  test('the effective lead gives each deadline one status', () {
    final today = DateTime.utc(2029, 12, 10);
    const cases = {
      null: DeadlineStatus.unconfigured,
      '2029-12-09': DeadlineStatus.expired,
      '2029-12-10': DeadlineStatus.urgent,
      '2029-12-13': DeadlineStatus.urgent,
      '2029-12-14': DeadlineStatus.upcoming,
      '2029-12-20': DeadlineStatus.upcoming,
      '2029-12-21': DeadlineStatus.valid,
    };
    for (final MapEntry(key: endDate, value: status) in cases.entries) {
      expect(_deadline(endDate).statusOn(today), status, reason: '$endDate');
    }
    expect(_deadline('2029-12-10').remainingDays(today), 0);
    expect(
      _deadline('2029-12-13', leadDays: 0).statusOn(today),
      DeadlineStatus.upcoming,
    );
  });

  test('calendar days ignore elapsed hours and support dates through 9999', () {
    final february28 = DateTime(2024, 2, 28, 23, 59);
    expect(_deadline('2024-03-01').remainingDays(february28), 2);
    final farFuture = _deadline('9999-12-31');
    expect(farFuture.endDate, DateTime.utc(9999, 12, 31));
    expect(deadlineIsoDate(farFuture.endDate!), '9999-12-31');
    expect(deadlineIsoDate(DateTime.utc(1, 1, 2)), '0001-01-02');
    expect(() => _deadline('2029-02-29'), throwsFormatException);
  });

  test('dashboard dates and rollover instants come from the server', () {
    final dashboard = DashboardSnapshot.fromJson({
      'today': '2029-12-10',
      'server_now': '2029-12-10T22:45:00Z',
      'next_day_at': '2029-12-10T23:00:00+00:00',
      'groups': [
        {
          'id': 'house',
          'icon': 'home',
          'names': {'en': 'Home', 'fr': 'Maison', 'ar': 'المنزل'},
          'types': [_deadlineJson('2029-12-13')],
        },
      ],
    });
    expect(dashboard.today, DateTime.utc(2029, 12, 10));
    expect(
      dashboard.nextDayAt!.difference(dashboard.serverNow!),
      const Duration(minutes: 15),
    );
    expect(dashboard.groups.single.nameFor('ar'), 'المنزل');
    expect(dashboard.groups.single.deadlines.single.nameFor('ar'), isNull);
  });

  test('date acknowledgement keeps the server values and exact amounts', () {
    final previous = _deadline('2029-12-12');
    final changed = previous.withSavedDates(
      DeadlineSave.fromJson({
        'start_date': '2029-12-10',
        'end_date': '2037-12-12',
        'date_revision': 2,
        'write_version': 5,
        'notes': 'Updated separately',
        'amount_mad': '999999999999.99',
      }),
    );
    expect(changed.startDate, DateTime.utc(2029, 12, 10));
    expect(changed.endDate, DateTime.utc(2037, 12, 12));
    expect(changed.dateRevision, 2);
    expect(changed.writeVersion, 5);
    expect(changed.notes, 'Updated separately');
    expect(changed.amountMad, '999999999999.99');
    expect(previous.amountMad, '19.90');
    expect(previous.dateRevision, 1);
  });
}

DashboardDeadline _deadline(String? endDate, {int leadDays = 3}) =>
    DashboardDeadline.fromJson(_deadlineJson(endDate, leadDays: leadDays));

Map<String, dynamic> _deadlineJson(String? endDate, {int leadDays = 3}) => {
  'id': 'insurance',
  'deadline_id': 'home-insurance',
  'icon': 'insurance',
  'names': {'en': 'Insurance', 'fr': 'Assurance'},
  'start_date': endDate == null ? null : '2020-01-01',
  'end_date': endDate,
  'date_revision': endDate == null ? 0 : 1,
  'write_version': endDate == null ? 0 : 1,
  'notes': null,
  'amount_mad': 19.9,
  'lead_days': leadDays,
};
