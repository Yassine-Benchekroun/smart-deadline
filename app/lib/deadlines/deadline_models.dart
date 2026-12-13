enum DeadlineStatus { expired, urgent, upcoming, valid, unconfigured }

class DashboardSnapshot {
  const DashboardSnapshot({
    required this.today,
    required this.groups,
    this.serverNow,
    this.nextDayAt,
  });

  factory DashboardSnapshot.fromJson(Map<String, dynamic> json) =>
      DashboardSnapshot(
        today: _readDate(json['today'] as String),
        groups: (json['groups'] as List<dynamic>)
            .map((row) => DashboardGroup.fromJson(row as Map<String, dynamic>))
            .toList(growable: false),
        serverNow: _readOptionalInstant(json['server_now'] as String?),
        nextDayAt: _readOptionalInstant(json['next_day_at'] as String?),
      );

  final DateTime today;

  /// Every category, including ones the user hid.
  final List<DashboardGroup> groups;
  final DateTime? serverNow;
  final DateTime? nextDayAt;

  /// Categories the user hid in Settings.
  int get hiddenCount => groups.where((group) => group.hidden).length;

  /// The same snapshot without the categories the user hid.
  DashboardSnapshot withoutHidden() => hiddenCount == 0
      ? this
      : DashboardSnapshot(
          today: today,
          groups: groups
              .where((group) => !group.hidden)
              .toList(growable: false),
          serverNow: serverNow,
          nextDayAt: nextDayAt,
        );
}

class DashboardGroup {
  const DashboardGroup({
    required this.id,
    required this.icon,
    required this.names,
    required this.deadlines,
    this.hidden = false,
    this.templateId,
    this.customName = false,
    this.categoryNames = const {},
  });

  factory DashboardGroup.fromJson(Map<String, dynamic> json) => DashboardGroup(
    id: json['id'] as String,
    icon: json['icon'] as String?,
    hidden: json['hidden'] == true,
    templateId: json['template_id'] as String?,
    customName: json['custom_name'] == true,
    categoryNames: json['category_names'] is Map
        ? Map<String, String>.from(json['category_names'] as Map)
        : const {},
    names: Map<String, String>.from(json['names'] as Map),
    deadlines: (json['types'] as List<dynamic>)
        .map((row) => DashboardDeadline.fromJson(row as Map<String, dynamic>))
        .toList(growable: false),
  );

  final String id;
  final String? icon;
  final Map<String, String> names;
  final List<DashboardDeadline> deadlines;

  /// Hidden by the user from home, calendar and reminders lists.
  final bool hidden;

  /// The category this group is a copy of, such as Vehicle for "Clio".
  final String? templateId;

  /// True once the user (or an administrator) gave this copy its own name.
  final bool customName;

  /// The names of the category itself, whatever this copy is called.
  final Map<String, String> categoryNames;

  String? nameFor(String languageCode) => _nameFor(names, languageCode);

  String? categoryNameFor(String languageCode) =>
      _nameFor(categoryNames, languageCode);
}

class DashboardDeadline {
  const DashboardDeadline({
    required this.id,
    required this.typeId,
    required this.icon,
    required this.names,
    required this.startDate,
    required this.endDate,
    required this.dateRevision,
    required this.writeVersion,
    required this.notes,
    required this.amountMad,
    required this.leadDays,
  });

  factory DashboardDeadline.fromJson(Map<String, dynamic> json) =>
      DashboardDeadline(
        id: json['deadline_id'] as String,
        typeId: json['id'] as String,
        icon: json['icon'] as String?,
        names: Map<String, String>.from(json['names'] as Map),
        startDate: _readOptionalDate(json['start_date'] as String?),
        endDate: _readOptionalDate(json['end_date'] as String?),
        dateRevision: json['date_revision'] as int,
        writeVersion: json['write_version'] as int,
        notes: json['notes'] as String?,
        amountMad: _readAmount(json['amount_mad']),
        leadDays: json['lead_days'] as int,
      );

  final String id;
  final String typeId;
  final String? icon;
  final Map<String, String> names;
  final DateTime? startDate;
  final DateTime? endDate;
  final int dateRevision;
  final int writeVersion;
  final String? notes;
  final String? amountMad;
  final int leadDays;

  String? nameFor(String languageCode) => _nameFor(names, languageCode);

  DashboardDeadline withSavedDates(DeadlineSave saved) => DashboardDeadline(
    id: id,
    typeId: typeId,
    icon: icon,
    names: names,
    startDate: saved.startDate,
    endDate: saved.endDate,
    dateRevision: saved.dateRevision,
    writeVersion: saved.writeVersion,
    notes: saved.notes,
    amountMad: saved.amountMad,
    leadDays: leadDays,
  );

  int? remainingDays(DateTime today) => endDate == null
      ? null
      : _asCalendarDate(endDate!).difference(_asCalendarDate(today)).inDays;

  DeadlineStatus statusOn(DateTime today) {
    final days = remainingDays(today);
    if (days == null) return DeadlineStatus.unconfigured;
    if (days < 0) return DeadlineStatus.expired;
    if (days <= leadDays) return DeadlineStatus.urgent;
    if (days <= leadDays + 7) return DeadlineStatus.upcoming;
    return DeadlineStatus.valid;
  }
}

class DeadlineSave {
  const DeadlineSave({
    required this.startDate,
    required this.endDate,
    required this.dateRevision,
    required this.writeVersion,
    this.notes,
    this.amountMad,
  });

  factory DeadlineSave.fromJson(Map<String, dynamic> json) => DeadlineSave(
    startDate: _readDate(json['start_date'] as String),
    endDate: _readDate(json['end_date'] as String),
    dateRevision: json['date_revision'] as int,
    writeVersion: json['write_version'] as int,
    notes: json['notes'] as String?,
    amountMad: _readAmount(json['amount_mad']),
  );

  final DateTime startDate;
  final DateTime endDate;
  final int dateRevision;
  final int writeVersion;
  final String? notes;
  final String? amountMad;
}

class RenewalRecord {
  const RenewalRecord({
    required this.id,
    required this.deadlineId,
    required this.userId,
    required this.oldStartDate,
    required this.oldEndDate,
    required this.newStartDate,
    required this.newEndDate,
    required this.oldRevision,
    required this.newRevision,
    required this.actorId,
    required this.acceptedAt,
    required this.notes,
    required this.amountMad,
  });

  factory RenewalRecord.fromJson(Map<String, dynamic> json) => RenewalRecord(
    id: json['id'] as String,
    deadlineId: json['deadline_id'] as String,
    userId: json['user_id'] as String,
    oldStartDate: _readDate(json['old_start_date'] as String),
    oldEndDate: _readDate(json['old_end_date'] as String),
    newStartDate: _readDate(json['new_start_date'] as String),
    newEndDate: _readDate(json['new_end_date'] as String),
    oldRevision: json['old_revision'] as int,
    newRevision: json['new_revision'] as int,
    actorId: json['actor_id'] as String?,
    acceptedAt: _readInstant(json['accepted_at'] as String),
    notes: json['notes'] as String?,
    amountMad: _readAmount(json['amount_mad']),
  );

  final String id;
  final String deadlineId;
  final String userId;
  final DateTime oldStartDate;
  final DateTime oldEndDate;
  final DateTime newStartDate;
  final DateTime newEndDate;
  final int oldRevision;
  final int newRevision;
  final String? actorId;
  final DateTime acceptedAt;
  final String? notes;
  final String? amountMad;
}

String deadlineIsoDate(DateTime date) {
  if (date.year < 1 || date.year > 9999) {
    throw const FormatException('Expected a four-digit calendar year');
  }
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

DateTime _asCalendarDate(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

DateTime _readDate(String value) {
  final parsed = DateTime.tryParse('${value}T00:00:00Z');
  if (parsed == null ||
      parsed.year < 1 ||
      parsed.year > 9999 ||
      deadlineIsoDate(parsed) != value) {
    throw const FormatException('Expected an ISO calendar date');
  }
  return parsed;
}

DateTime? _readOptionalDate(String? value) =>
    value == null ? null : _readDate(value);

DateTime _readInstant(String value) {
  final parsed = DateTime.tryParse(value);
  if (parsed == null || !parsed.isUtc) {
    throw const FormatException('Expected an ISO timestamp with an offset');
  }
  return parsed;
}

DateTime? _readOptionalInstant(String? value) =>
    value == null ? null : _readInstant(value);

String? _readAmount(Object? value) => switch (value) {
  null => null,
  String amount => amount,
  num amount when amount.isFinite => amount.toStringAsFixed(2),
  _ => throw const FormatException('Expected a MAD amount'),
};

String? _nameFor(Map<String, String> names, String languageCode) {
  final name = names[languageCode]?.trim();
  return name == null || name.isEmpty ? null : name;
}
