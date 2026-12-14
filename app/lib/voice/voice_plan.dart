import '../deadlines/deadline_models.dart';
import '../tasks/task_models.dart';

/// A new item (a second car, a house...) the assistant heard the user ask for.
class VoiceNewItem {
  const VoiceNewItem({
    required this.ref,
    required this.templateId,
    required this.name,
  });

  factory VoiceNewItem.fromJson(Map<String, dynamic> json) => VoiceNewItem(
    ref: json['ref'] as String,
    templateId: json['template_id'] as String,
    name: json['name'] as String? ?? '',
  );

  /// "n1", "n2"...: how the suggested dates point at this item.
  final String ref;
  final String templateId;
  final String name;
}

/// A date the assistant heard for one section of one item, such as the
/// insurance of the car "Clio". Either [instanceId] or [newItemRef] is set.
class VoiceDeadline {
  const VoiceDeadline({
    required this.templateId,
    required this.typeId,
    required this.endDate,
    this.instanceId,
    this.newItemRef,
    this.confidence = 1,
  });

  factory VoiceDeadline.fromJson(Map<String, dynamic> json) => VoiceDeadline(
    templateId: json['template_id'] as String,
    typeId: json['type_id'] as String,
    instanceId: json['instance_id'] as String?,
    newItemRef: json['new_item_ref'] as String?,
    endDate: _date(json['end_date'] as String),
    confidence: (json['confidence'] as num?)?.toDouble() ?? 1,
  );

  final String templateId;
  final String typeId;
  final String? instanceId;
  final String? newItemRef;
  final DateTime endDate;
  final double confidence;

  bool get needsCheck => confidence < 0.6;
}

/// What the user confirmed on the review screen. Saved all or none.
class VoicePlan {
  const VoicePlan({
    this.newItems = const [],
    this.deadlines = const [],
    this.tasks = const [],
  });

  final List<VoicePlanItem> newItems;
  final List<VoicePlanDate> deadlines;
  final List<TaskDraft> tasks;

  int get size => newItems.length + deadlines.length + tasks.length;

  Map<String, Object?> toJson() => {
    'new_items': [for (final item in newItems) item.toJson()],
    'deadlines': [for (final date in deadlines) date.toJson()],
    'tasks': [for (final task in tasks) task.toJson()],
  };
}

class VoicePlanItem {
  const VoicePlanItem({
    required this.ref,
    required this.templateId,
    required this.name,
  });

  final String ref;
  final String templateId;
  final String name;

  Map<String, Object?> toJson() => {
    'ref': ref,
    'template_id': templateId,
    'name': name.trim(),
  };
}

/// A date for an existing deadline (with the revision the user saw) or for
/// a section of a new item.
class VoicePlanDate {
  VoicePlanDate.existing(DashboardDeadline deadline, this.endDate)
    : deadlineId = deadline.id,
      expectedRevision = deadline.dateRevision,
      newItemRef = null,
      typeId = null;

  const VoicePlanDate.forNewItem({
    required String this.newItemRef,
    required String this.typeId,
    required this.endDate,
  }) : deadlineId = null,
       expectedRevision = null;

  final String? deadlineId;
  final int? expectedRevision;
  final String? newItemRef;
  final String? typeId;
  final DateTime endDate;

  Map<String, Object?> toJson() => {
    if (deadlineId != null) ...{
      'deadline_id': deadlineId,
      'expected_revision': expectedRevision,
    } else ...{
      'new_item_ref': newItemRef,
      'type_id': typeId,
    },
    'end_date': deadlineIsoDate(endDate),
  };
}

DateTime _date(String value) {
  final parsed = DateTime.parse(value);
  return DateTime(parsed.year, parsed.month, parsed.day);
}
