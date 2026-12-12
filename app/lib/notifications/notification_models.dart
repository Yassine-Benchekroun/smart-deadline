enum NotificationState {
  pending,
  leased,
  inFlight,
  accepted,
  delivered,
  failed,
  cancelled,
  uncertain,
  mixed;

  static NotificationState parse(String value) => switch (value) {
    'pending' => pending,
    'leased' => leased,
    'in_flight' => inFlight,
    'accepted' => accepted,
    'delivered' => delivered,
    'failed' => failed,
    'cancelled' => cancelled,
    'uncertain' => uncertain,
    'mixed' => mixed,
    _ => throw FormatException('Unknown notification state $value'),
  };
}

class NotificationRecord {
  const NotificationRecord({
    required this.id,
    required this.deadlineId,
    required this.localDay,
    required this.scheduledAt,
    required this.state,
    required this.outdated,
    this.title,
    this.body,
    this.locale,
  });

  factory NotificationRecord.fromJson(Map<String, dynamic> json) =>
      NotificationRecord(
        id: json['id'] as String,
        deadlineId: json['deadline_id'] as String,
        localDay: DateTime.parse('${json['local_day']}T00:00:00Z'),
        scheduledAt: DateTime.parse(json['scheduled_at'] as String),
        state: NotificationState.parse(json['state'] as String),
        outdated: json['outdated'] as bool? ?? false,
        title: json['title'] as String?,
        body: json['body'] as String?,
        locale: json['locale'] as String?,
      );

  final String id;
  final String deadlineId;
  final DateTime localDay;
  final DateTime scheduledAt;
  final NotificationState state;
  final bool outdated;
  final String? title;
  final String? body;
  final String? locale;
}

enum PushPermission { granted, denied, notDetermined, unsupported }

/// A push opened by the user. The deadline is refetched under current access.
class PushOpen {
  const PushOpen(this.deadlineId);

  final String deadlineId;

  static PushOpen? fromData(Map<String, dynamic> data) {
    final id = data['deadline_id'];
    if (data['route'] != 'deadline' || id is! String) return null;
    final valid = RegExp(
      r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$',
      caseSensitive: false,
    ).hasMatch(id);
    return valid ? PushOpen(id) : null;
  }
}

class PushAlert {
  const PushAlert({required this.title, required this.body, this.open});

  final String title;
  final String body;
  final PushOpen? open;
}
