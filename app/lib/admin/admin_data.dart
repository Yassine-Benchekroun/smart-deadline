import 'package:supabase_flutter/supabase_flutter.dart';

import '../notifications/notification_models.dart';

int _count(Object? value) => (value as num?)?.toInt() ?? 0;

/// Aggregate counts for the administrator overview. No personal data.
class AdminOverview {
  const AdminOverview({
    required this.usersTotal,
    required this.usersActive,
    required this.usersPending,
    required this.usersDeactivated,
    required this.categoriesPublished,
    required this.deadlinesConfigured,
    required this.deadlinesUrgent,
    required this.deadlinesExpired,
    required this.remindersSent,
    required this.remindersFailed,
    required this.remindersUncertain,
    required this.remindersWaiting,
    required this.devices,
  });

  factory AdminOverview.fromJson(Map<String, dynamic> json) => AdminOverview(
    usersTotal: _count(json['users_total']),
    usersActive: _count(json['users_active']),
    usersPending: _count(json['users_pending']),
    usersDeactivated: _count(json['users_deactivated']),
    categoriesPublished: _count(json['categories_published']),
    deadlinesConfigured: _count(json['deadlines_configured']),
    deadlinesUrgent: _count(json['deadlines_urgent']),
    deadlinesExpired: _count(json['deadlines_expired']),
    remindersSent: _count(json['reminders_sent_7d']),
    remindersFailed: _count(json['reminders_failed_7d']),
    remindersUncertain: _count(json['reminders_uncertain_7d']),
    remindersWaiting: _count(json['reminders_waiting']),
    devices: _count(json['devices_registered']),
  );

  final int usersTotal;
  final int usersActive;
  final int usersPending;
  final int usersDeactivated;
  final int categoriesPublished;
  final int deadlinesConfigured;
  final int deadlinesUrgent;
  final int deadlinesExpired;
  final int remindersSent;
  final int remindersFailed;
  final int remindersUncertain;
  final int remindersWaiting;
  final int devices;
}

/// A failed, uncertain or partly delivered reminder.
class ReminderProblem {
  const ReminderProblem({
    required this.id,
    required this.account,
    required this.typeNames,
    required this.localDay,
    required this.scheduledAt,
    required this.state,
    this.outcome,
  });

  factory ReminderProblem.fromJson(Map<String, dynamic> json) =>
      ReminderProblem(
        id: json['id'] as String,
        account: json['account'] as String?,
        typeNames: {
          for (final entry
              in ((json['type_names'] as Map?) ?? const {}).entries)
            entry.key as String: entry.value as String,
        },
        localDay: DateTime.parse('${json['local_day']}T00:00:00Z'),
        scheduledAt: DateTime.parse(json['scheduled_at'] as String),
        state: NotificationState.parse(json['state'] as String),
        outcome: json['outcome'] as String?,
      );

  final String id;
  final String? account;
  final Map<String, String> typeNames;
  final DateTime localDay;
  final DateTime scheduledAt;
  final NotificationState state;
  final String? outcome;

  String typeName(String language) =>
      typeNames[language] ??
      typeNames['en'] ??
      typeNames.values.firstOrNull ??
      '';
}

/// One recorded sensitive change.
class AuditEntry {
  const AuditEntry({
    required this.id,
    required this.action,
    required this.createdAt,
    required this.targetType,
    this.actor,
    this.target,
    this.before = const {},
    this.after = const {},
  });

  factory AuditEntry.fromJson(Map<String, dynamic> json) => AuditEntry(
    id: json['id'] as String,
    action: json['action'] as String,
    createdAt: DateTime.parse(json['created_at'] as String),
    targetType: json['target_type'] as String,
    actor: json['actor'] as String?,
    target: json['target'] as String?,
    before: Map<String, dynamic>.from((json['before'] as Map?) ?? const {}),
    after: Map<String, dynamic>.from((json['after'] as Map?) ?? const {}),
  );

  final String id;
  final String action;
  final DateTime createdAt;
  final String targetType;
  final String? actor;
  final String? target;
  final Map<String, dynamic> before;
  final Map<String, dynamic> after;

  /// Changed fields as `field: old → new`, in a stable order.
  List<String> get changes {
    final keys = {...before.keys, ...after.keys}.toList()..sort();
    return [
      for (final key in keys)
        if (before.containsKey(key) && after.containsKey(key))
          '$key: ${before[key]} → ${after[key]}'
        else if (after.containsKey(key))
          '$key: ${after[key]}'
        else
          '$key: ${before[key]} → –',
    ];
  }
}

/// Read models for the administrator screens. Every call is checked on the
/// server for a verified administrator.
abstract class AdminData {
  Future<AdminOverview> overview();
  Future<List<ReminderProblem>> problems({DateTime? before});
  Future<List<AuditEntry>> audit({AuditEntry? after});
}

class SupabaseAdminData implements AdminData {
  SupabaseAdminData(this._client);

  static const pageSize = 30;
  final SupabaseClient _client;

  Future<T> _call<T>(String name, Map<String, dynamic> params) =>
      _client.schema('api').rpc<T>(name, params: params);

  @override
  Future<AdminOverview> overview() async => AdminOverview.fromJson(
    await _call<Map<String, dynamic>>('admin_overview', {}),
  );

  @override
  Future<List<ReminderProblem>> problems({DateTime? before}) async {
    final rows = await _call<List<dynamic>>('admin_reminder_problems', {
      'p_before': before?.toUtc().toIso8601String(),
      'p_limit': pageSize,
    });
    return [
      for (final row in rows)
        ReminderProblem.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<List<AuditEntry>> audit({AuditEntry? after}) async {
    final rows = await _call<List<dynamic>>('audit_log_page', {
      'p_before': after?.createdAt.toUtc().toIso8601String(),
      'p_before_id': after?.id,
      'p_limit': pageSize,
    });
    return [
      for (final row in rows)
        AuditEntry.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }
}
