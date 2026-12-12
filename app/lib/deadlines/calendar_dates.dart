enum CalendarPeriod { day, week, month, year }

final calendarFirst = DateTime.utc(1);
final calendarLast = DateTime.utc(9999, 12, 31);

DateTime calendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

bool inCalendar(DateTime date) =>
    !date.isBefore(calendarFirst) && !date.isAfter(calendarLast);

DateTime calendarWeekStart(DateTime date, int firstWeekday) {
  final offset = (date.weekday % 7 - firstWeekday) % 7;
  return calendarDay(date).subtract(Duration(days: offset));
}

List<DateTime> calendarGrid(
  DateTime date,
  CalendarPeriod period,
  int firstWeekday,
) {
  final month = DateTime.utc(date.year, date.month);
  final start = calendarWeekStart(
    period == CalendarPeriod.week ? date : month,
    firstWeekday,
  );
  final daysInView = DateTime.utc(
    date.year,
    date.month + 1,
  ).difference(start).inDays;
  final weeks = period == CalendarPeriod.week ? 1 : (daysInView + 6) ~/ 7;
  final span = weeks * 7;
  return List.generate(span, (index) => start.add(Duration(days: index)));
}

DateTime? moveCalendar(
  DateTime date,
  CalendarPeriod period,
  int step, {
  int firstWeekday = 0,
}) {
  if (period == CalendarPeriod.day) {
    final next = calendarDay(date).add(Duration(days: step));
    return inCalendar(next) ? next : null;
  }
  if (period == CalendarPeriod.week) {
    final offset = Duration(days: step * 7);
    final nextStart = calendarWeekStart(date, firstWeekday).add(offset);
    final nextEnd = nextStart.add(const Duration(days: 6));
    if (nextEnd.isBefore(calendarFirst) || nextStart.isAfter(calendarLast)) {
      return null;
    }
    final next = calendarDay(date).add(offset);
    if (next.isBefore(calendarFirst)) return calendarFirst;
    return next.isAfter(calendarLast) ? calendarLast : next;
  }
  final month = DateTime.utc(
    date.year,
    date.month + (period == CalendarPeriod.year ? step * 12 : step),
  );
  if (!inCalendar(month)) return null;
  final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
  return DateTime.utc(month.year, month.month, date.day.clamp(1, lastDay));
}
