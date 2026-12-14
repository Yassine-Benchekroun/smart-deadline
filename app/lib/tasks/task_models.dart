enum TaskPriority { low, normal, high }

TaskPriority taskPriorityFrom(Object? value) => switch (value) {
  'low' => TaskPriority.low,
  'high' => TaskPriority.high,
  _ => TaskPriority.normal,
};

/// A task saved in My tasks.
class UserTask {
  const UserTask({
    required this.id,
    required this.title,
    required this.priority,
    this.dueAt,
    this.notes,
    this.doneAt,
    this.fromVoice = false,
  });

  factory UserTask.fromJson(Map<String, dynamic> json) => UserTask(
    id: json['id'] as String,
    title: json['title'] as String,
    priority: taskPriorityFrom(json['priority']),
    dueAt: _instant(json['due_at']),
    notes: json['notes'] as String?,
    doneAt: _instant(json['done_at']),
    fromVoice: json['source'] == 'voice',
  );

  final String id;
  final String title;
  final TaskPriority priority;
  final DateTime? dueAt;
  final String? notes;
  final DateTime? doneAt;
  final bool fromVoice;

  bool get done => doneAt != null;
}

/// A task the user is still reviewing before it is saved.
class TaskDraft {
  TaskDraft({
    this.title = '',
    this.dueAt,
    this.priority = TaskPriority.normal,
    this.notes = '',
    this.confidence = 1,
  });

  factory TaskDraft.fromJson(Map<String, dynamic> json) => TaskDraft(
    title: json['title'] as String? ?? '',
    dueAt: _instant(json['due_at']),
    priority: taskPriorityFrom(json['priority']),
    notes: json['notes'] as String? ?? '',
    confidence: (json['confidence'] as num?)?.toDouble() ?? 1,
  );

  String title;
  DateTime? dueAt;
  TaskPriority priority;
  String notes;

  /// How sure the assistant was, from 0 to 1. Low values are flagged.
  final double confidence;

  bool get needsCheck => confidence < 0.6;

  Map<String, Object?> toJson() => {
    'title': title.trim(),
    'due_at': dueAt?.toUtc().toIso8601String(),
    'priority': priority.name,
    'notes': notes.trim(),
  };
}

DateTime? _instant(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;
