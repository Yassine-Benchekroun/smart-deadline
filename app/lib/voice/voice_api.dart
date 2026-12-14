import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../tasks/task_models.dart';
import 'voice_plan.dart';

/// Today's voice allowance, as the server counts it.
class VoiceUsage {
  const VoiceUsage({
    required this.limitSeconds,
    required this.usedSeconds,
    required this.remainingSeconds,
    this.resetsAt,
    this.maxRecordingSeconds = 60,
    this.available = true,
    this.code,
  });

  factory VoiceUsage.fromJson(Map<String, dynamic> json) => VoiceUsage(
    limitSeconds: (json['limit_seconds'] as num?)?.toInt() ?? 300,
    usedSeconds: (json['used_seconds_today'] as num?)?.toInt() ?? 0,
    remainingSeconds: (json['remaining_seconds_today'] as num?)?.toInt() ?? 0,
    resetsAt: json['resets_at'] is String
        ? DateTime.tryParse(json['resets_at'] as String)?.toLocal()
        : null,
    maxRecordingSeconds: (json['max_recording_seconds'] as num?)?.toInt() ?? 60,
    available: json['available'] as bool? ?? true,
    code: json['code'] as String? ?? json['error'] as String?,
  );

  final int limitSeconds;
  final int usedSeconds;
  final int remainingSeconds;
  final DateTime? resetsAt;
  final int maxRecordingSeconds;
  final bool available;
  final String? code;

  bool get dailyLimitReached =>
      code == VoiceApi.dailyLimit || usedSeconds >= limitSeconds;

  /// The longest recording allowed right now.
  int get recordingSeconds => remainingSeconds < maxRecordingSeconds
      ? remainingSeconds
      : maxRecordingSeconds;

  VoiceUsage copyWith({int? used, int? remaining, DateTime? resetsAt}) =>
      VoiceUsage(
        limitSeconds: limitSeconds,
        usedSeconds: used ?? usedSeconds,
        remainingSeconds: remaining ?? remainingSeconds,
        resetsAt: resetsAt ?? this.resetsAt,
        maxRecordingSeconds: maxRecordingSeconds,
        available: available,
        code: code,
      );
}

/// What the server made of one recording. Nothing is saved yet.
class VoiceResult {
  const VoiceResult({
    required this.transcript,
    required this.tasks,
    this.newItems = const [],
    this.deadlines = const [],
    required this.fallback,
    required this.chargedSeconds,
    required this.usage,
  });

  factory VoiceResult.fromJson(Map<String, dynamic> json) => VoiceResult(
    transcript: json['transcript'] as String? ?? '',
    tasks: [
      for (final row in json['tasks'] as List<dynamic>? ?? const [])
        TaskDraft.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    newItems: [
      for (final row in json['new_items'] as List<dynamic>? ?? const [])
        VoiceNewItem.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    deadlines: [
      for (final row in json['deadlines'] as List<dynamic>? ?? const [])
        VoiceDeadline.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    fallback: json['fallback'] == true,
    chargedSeconds: (json['charged_seconds'] as num?)?.toInt() ?? 0,
    usage: VoiceUsage.fromJson(json),
  );

  final String transcript;
  final List<TaskDraft> tasks;

  /// New items the user asked for, such as a second car.
  final List<VoiceNewItem> newItems;

  /// Dates for sections of the user's items, existing or new.
  final List<VoiceDeadline> deadlines;

  /// True when smart extraction was unavailable: the user writes the task.
  final bool fallback;
  final int chargedSeconds;
  final VoiceUsage usage;
}

class VoiceException implements Exception {
  const VoiceException(this.code, {this.usage});

  final String code;

  /// Present when the server sent the latest allowance with the error.
  final VoiceUsage? usage;

  @override
  String toString() => 'VoiceException($code)';
}

abstract interface class VoiceApi {
  static const dailyLimit = 'VOICE_DAILY_LIMIT_REACHED';
  static const globalLimit = 'VOICE_GLOBAL_LIMIT_REACHED';
  static const notConfigured = 'VOICE_NOT_CONFIGURED';
  static const rateLimited = 'VOICE_RATE_LIMITED';
  static const transcriptionFailed = 'TRANSCRIPTION_FAILED';
  static const tooLong = 'AUDIO_TOO_LONG';
  static const network = 'NETWORK';

  Future<VoiceUsage> status();

  /// [language] is the app language (en, fr or ar): everything the
  /// assistant writes comes back in it.
  Future<VoiceResult> transcribe(
    Uint8List audio,
    String mimeType, {
    required String language,
  });
}

/// Talks to the voice-transcribe Edge Function. The app never calls the
/// speech or language providers itself.
class SupabaseVoiceApi implements VoiceApi {
  const SupabaseVoiceApi(this._client);

  static const _function = 'voice-transcribe';
  final SupabaseClient _client;

  @override
  Future<VoiceUsage> status() => _call(
    () => _client.functions.invoke(_function, method: HttpMethod.get),
    VoiceUsage.fromJson,
  );

  @override
  Future<VoiceResult> transcribe(
    Uint8List audio,
    String mimeType, {
    required String language,
  }) => _call(
    () => _client.functions.invoke(
      _function,
      body: audio,
      headers: {'Content-Type': mimeType, 'X-App-Language': language},
    ),
    VoiceResult.fromJson,
  );

  Future<T> _call<T>(
    Future<FunctionResponse> Function() send,
    T Function(Map<String, dynamic>) read,
  ) async {
    try {
      final response = await send();
      return read(Map<String, dynamic>.from(response.data as Map));
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map) {
        final json = Map<String, dynamic>.from(details);
        throw VoiceException(
          json['error'] as String? ?? 'HTTP_${error.status}',
          usage: json.containsKey('remaining_seconds_today')
              ? VoiceUsage.fromJson(json)
              : null,
        );
      }
      throw VoiceException('HTTP_${error.status}');
    } on VoiceException {
      rethrow;
    } catch (_) {
      throw const VoiceException(VoiceApi.network);
    }
  }
}
