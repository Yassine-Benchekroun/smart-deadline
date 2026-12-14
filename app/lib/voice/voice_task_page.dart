import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../tasks/task_models.dart';
import '../tasks/task_repository.dart';
import 'voice_api.dart';
import 'voice_recorder.dart';

/// Everything the voice screen needs; only on the user's own dashboard.
class VoiceTasks {
  const VoiceTasks({
    required this.api,
    required this.tasks,
    required this.recorder,
  });

  final VoiceApi api;
  final TaskStore tasks;
  final VoiceRecorder Function() recorder;
}

/// "0:47", "5:00".
String formatVoiceSeconds(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  return '${safe ~/ 60}:${(safe % 60).toString().padLeft(2, '0')}';
}

enum _Stage {
  loading,
  idle,
  unsupported,
  requesting,
  denied,
  recording,
  processing,
  review,
  error,
}

/// Opens the voice screen. Returns how many tasks were saved, or null.
Future<int?> openVoiceTasks(BuildContext context, VoiceTasks voice) =>
    Navigator.of(context).push<int>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => VoiceTaskPage(voice: voice),
      ),
    );

class VoiceTaskPage extends StatefulWidget {
  const VoiceTaskPage({super.key, required this.voice, this.now});

  final VoiceTasks voice;

  /// The clock for the recording timer; replaced in tests.
  final DateTime Function()? now;

  @override
  State<VoiceTaskPage> createState() => _VoiceTaskPageState();
}

class _VoiceTaskPageState extends State<VoiceTaskPage> {
  late final VoiceRecorder _recorder = widget.voice.recorder();
  var _stage = _Stage.loading;
  VoiceUsage? _usage;
  String? _code;
  Timer? _timer;
  DateTime? _startedAt;
  int _limitMs = 0;
  VoiceRecording? _lastRecording;
  int? _lastCharged;
  String _transcript = '';
  bool _fallback = false;
  bool _saving = false;
  bool _saveFailed = false;
  var _drafts = <_DraftFields>[];

  @override
  void initState() {
    super.initState();
    unawaited(_loadStatus());
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final draft in _drafts) {
      draft.dispose();
    }
    unawaited(_recorder.dispose().catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _loadStatus() async {
    setState(() {
      _stage = _Stage.loading;
      _code = null;
    });
    try {
      final supported = await _recorder.isSupported();
      final usage = await widget.voice.api.status();
      if (!mounted) return;
      setState(() {
        _usage = usage;
        _code = usage.available ? null : usage.code;
        _stage = supported ? _Stage.idle : _Stage.unsupported;
      });
    } on VoiceException catch (error) {
      if (mounted) _fail(error.code, usage: error.usage);
    }
  }

  void _fail(String code, {VoiceUsage? usage}) => setState(() {
    if (usage != null) _usage = usage;
    _code = code;
    _stage = switch (code) {
      VoiceApi.dailyLimit ||
      VoiceApi.globalLimit ||
      VoiceApi.notConfigured => _Stage.idle,
      _ => _Stage.error,
    };
  });

  bool get _canRecord {
    final usage = _usage;
    return usage != null &&
        usage.available &&
        _code != VoiceApi.dailyLimit &&
        _code != VoiceApi.globalLimit &&
        _code != VoiceApi.notConfigured &&
        usage.remainingSeconds > 0 &&
        !usage.dailyLimitReached;
  }

  Future<void> _record() async {
    final usage = _usage;
    if (usage == null || !_canRecord) return;
    setState(() => _stage = _Stage.requesting);
    final allowed = await _recorder.requestPermission();
    if (!mounted) return;
    if (!allowed) {
      setState(() => _stage = _Stage.denied);
      return;
    }
    try {
      await _recorder.start();
    } catch (_) {
      if (mounted) setState(() => _stage = _Stage.unsupported);
      return;
    }
    if (!mounted) return;
    // Stop a little before the allowance so the file never runs over it.
    _limitMs = (usage.recordingSeconds * 1000 - 700).clamp(500, 60000);
    _startedAt = _now();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_elapsed.inMilliseconds >= _limitMs) {
        unawaited(_stop());
      } else {
        setState(() {});
      }
    });
    setState(() {
      _stage = _Stage.recording;
      _lastCharged = null;
    });
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  Duration get _elapsed {
    final started = _startedAt;
    return started == null ? Duration.zero : _now().difference(started);
  }

  Future<void> _stop() async {
    if (_stage != _Stage.recording) return;
    _timer?.cancel();
    _startedAt = null;
    setState(() => _stage = _Stage.processing);
    VoiceRecording? recording;
    try {
      recording = await _recorder.stop();
    } catch (_) {
      recording = null;
    }
    if (!mounted) return;
    if (recording == null || recording.bytes.isEmpty) {
      _fail('RECORDING_FAILED');
      return;
    }
    _lastRecording = recording;
    await _upload(recording);
  }

  Future<void> _upload(VoiceRecording recording) async {
    setState(() => _stage = _Stage.processing);
    try {
      final result = await widget.voice.api.transcribe(
        recording.bytes,
        recording.mimeType,
      );
      if (!mounted) return;
      _lastRecording = null;
      for (final draft in _drafts) {
        draft.dispose();
      }
      final drafts = result.fallback
          ? [
              TaskDraft(
                title: result.transcript.length > 200
                    ? result.transcript.substring(0, 200)
                    : result.transcript,
                notes: result.transcript.length > 200 ? result.transcript : '',
              ),
            ]
          : result.tasks;
      setState(() {
        _usage = result.usage;
        _lastCharged = result.chargedSeconds;
        _transcript = result.transcript;
        _fallback = result.fallback;
        _drafts = [for (final draft in drafts) _DraftFields(draft)];
        _saveFailed = false;
        _code = result.transcript.isEmpty ? 'NOTHING_HEARD' : null;
        _stage = result.transcript.isEmpty ? _Stage.idle : _Stage.review;
      });
    } on VoiceException catch (error) {
      if (!mounted) return;
      // A refused or failed request was not charged: keep it for a retry
      // only when the failure was on the way there.
      if (error.code != VoiceApi.network &&
          error.code != VoiceApi.transcriptionFailed &&
          !error.code.startsWith('HTTP_5')) {
        _lastRecording = null;
      }
      _fail(error.code, usage: error.usage);
    }
  }

  Future<void> _retry() async {
    final recording = _lastRecording;
    if (recording != null) {
      await _upload(recording);
    } else {
      await _loadStatus();
    }
  }

  Future<void> _save() async {
    final drafts = [for (final draft in _drafts) draft.read()];
    if (drafts.isEmpty || drafts.any((draft) => draft.title.trim().isEmpty)) {
      return;
    }
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      final count = await widget.voice.tasks.create(drafts, fromVoice: true);
      if (mounted) Navigator.of(context).pop(count);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveFailed = true;
        });
      }
    }
  }

  Future<void> _close() async {
    if (_stage == _Stage.recording) {
      _timer?.cancel();
      await _recorder.cancel().catchError((Object _) {});
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    return PopScope(
      canPop: _stage != _Stage.recording && _stage != _Stage.processing,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: labels.voiceCancel,
            icon: const Icon(Icons.close),
            onPressed: _stage == _Stage.processing || _saving ? null : _close,
          ),
          title: Text(
            _stage == _Stage.review
                ? labels.voiceReviewTitle
                : labels.voiceTitle,
          ),
        ),
        body: SafeArea(
          child: switch (_stage) {
            _Stage.review => _review(context),
            _ => _recorderBody(context),
          },
        ),
        bottomNavigationBar: _stage == _Stage.review ? _saveBar(context) : null,
      ),
    );
  }

  Widget _allowance(BuildContext context) {
    final labels = context.l10n;
    final usage = _usage;
    if (usage == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final limit = formatVoiceSeconds(usage.limitSeconds);
    final recording = _stage == _Stage.recording;
    final remaining = recording
        ? usage.remainingSeconds - _elapsed.inSeconds
        : usage.remainingSeconds;
    final full = usage.dailyLimitReached || _code == VoiceApi.dailyLimit;
    return Card(
      key: const ValueKey('voice-allowance'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              full
                  ? labels.voiceUsedToday(limit, limit)
                  : labels.voiceAllowance(formatVoiceSeconds(remaining), limit),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: usage.limitSeconds == 0
                  ? 1
                  : ((usage.limitSeconds - remaining) / usage.limitSeconds)
                        .clamp(0.0, 1.0),
              semanticsLabel: labels.voiceUsedToday(
                formatVoiceSeconds(usage.limitSeconds - remaining),
                limit,
              ),
            ),
            if (_lastCharged case final charged?) ...[
              const SizedBox(height: 8),
              Text(labels.voiceLastUsed(formatVoiceSeconds(charged))),
            ],
          ],
        ),
      ),
    );
  }

  Widget _recorderBody(BuildContext context) {
    final labels = context.l10n;
    final theme = Theme.of(context);
    final usage = _usage;
    final message = _message(context);
    final recording = _stage == _Stage.recording;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _allowance(context),
        const SizedBox(height: 12),
        if (_stage == _Stage.idle || _stage == _Stage.requesting)
          Card(
            color: theme.colorScheme.secondaryContainer,
            child: ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: Text(labels.voiceSilenceWarning),
              subtitle: Text(
                labels.voiceLanguagesHint(
                  formatVoiceSeconds(usage?.recordingSeconds ?? 60),
                ),
              ),
            ),
          ),
        if (message != null)
          Card(
            key: const ValueKey('voice-message'),
            color: _stage == _Stage.error || _stage == _Stage.denied
                ? theme.colorScheme.errorContainer
                : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(message),
            ),
          ),
        const SizedBox(height: 24),
        if (_stage == _Stage.loading || _stage == _Stage.requesting)
          const Center(child: CircularProgressIndicator()),
        if (_stage == _Stage.processing) ...[
          const Center(child: CircularProgressIndicator()),
          const SizedBox(height: 16),
          Text(labels.voiceProcessing, textAlign: TextAlign.center),
        ],
        if (recording) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              formatVoiceSeconds(_elapsed.inSeconds),
              key: const ValueKey('voice-timer'),
              textAlign: TextAlign.center,
              style: theme.textTheme.displayMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Text(
            labels.voiceRecordingLimit(
              formatVoiceSeconds((_limitMs / 1000).ceil()),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          Center(
            child: FilledButton.icon(
              key: const ValueKey('voice-stop'),
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
                foregroundColor: theme.colorScheme.onError,
                minimumSize: const Size(160, 56),
              ),
              icon: const Icon(Icons.stop),
              label: Text(labels.voiceStop),
              onPressed: _stop,
            ),
          ),
        ],
        if (_stage == _Stage.idle)
          Center(
            child: FilledButton.icon(
              key: const ValueKey('voice-record'),
              style: FilledButton.styleFrom(minimumSize: const Size(200, 56)),
              icon: const Icon(Icons.mic),
              label: Text(labels.voiceStart),
              onPressed: _canRecord ? _record : null,
            ),
          ),
        if (_stage == _Stage.denied || _stage == _Stage.error)
          Center(
            child: FilledButton.icon(
              key: const ValueKey('voice-retry'),
              icon: const Icon(Icons.refresh),
              label: Text(labels.voiceTryAgain),
              onPressed: _stage == _Stage.denied ? _loadStatus : _retry,
            ),
          ),
      ],
    );
  }

  String? _message(BuildContext context) {
    final labels = context.l10n;
    if (_stage == _Stage.unsupported) return labels.voiceUnsupported;
    if (_stage == _Stage.denied) return labels.voicePermissionDenied;
    if (_stage == _Stage.requesting) return labels.voicePermissionAsk;
    final reset = _usage?.resetsAt;
    final resetTime = reset == null
        ? ''
        : DateFormat.Hm(Localizations.localeOf(context).toLanguageTag())
              .format(reset);
    return switch (_code) {
      null => null,
      VoiceApi.dailyLimit => labels.voiceLimitReached(resetTime),
      VoiceApi.globalLimit => labels.voiceGlobalLimit,
      VoiceApi.notConfigured => labels.voiceNotConfigured,
      VoiceApi.rateLimited => labels.voiceRateLimited,
      VoiceApi.tooLong => labels.voiceTooLong,
      'NOTHING_HEARD' => labels.voiceNothingHeard,
      VoiceApi.transcriptionFailed => labels.voiceTranscriptionFailed,
      _ => labels.voiceError,
    };
  }

  Widget _review(BuildContext context) {
    final labels = context.l10n;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _allowance(context),
        const SizedBox(height: 12),
        if (_fallback)
          Card(
            key: const ValueKey('voice-fallback'),
            color: theme.colorScheme.tertiaryContainer,
            child: ListTile(
              leading: const Icon(Icons.edit_note),
              title: Text(labels.voiceManualTitle),
              subtitle: Text(labels.voiceManualMessage),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(labels.voiceYouSaid, style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                SelectableText(
                  _transcript,
                  key: const ValueKey('voice-transcript'),
                ),
              ],
            ),
          ),
        ),
        if (_drafts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(labels.voiceNoTasks),
          ),
        for (final (index, draft) in _drafts.indexed)
          _DraftEditor(
            key: ObjectKey(draft),
            index: index,
            fields: draft,
            onChanged: () => setState(() {}),
            onRemove: () => setState(() {
              _drafts = [..._drafts]..remove(draft);
              draft.dispose();
            }),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('voice-add-task'),
            icon: const Icon(Icons.add),
            label: Text(labels.voiceAddTask),
            onPressed: () => setState(
              () => _drafts = [..._drafts, _DraftFields(TaskDraft())],
            ),
          ),
        ),
        if (_saveFailed)
          Text(
            labels.voiceSaveFailed,
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }

  Widget _saveBar(BuildContext context) {
    final labels = context.l10n;
    final ready =
        _drafts.isNotEmpty &&
        _drafts.every((draft) => draft.title.text.trim().isNotEmpty);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const ValueKey('voice-cancel'),
                onPressed: _saving ? null : _close,
                child: Text(labels.voiceCancel),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                key: const ValueKey('voice-save'),
                onPressed: ready && !_saving ? _save : null,
                child: _saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(labels.voiceSave),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DraftFields {
  _DraftFields(TaskDraft draft)
    : title = TextEditingController(text: draft.title),
      notes = TextEditingController(text: draft.notes),
      dueAt = draft.dueAt,
      priority = draft.priority,
      needsCheck = draft.needsCheck,
      dateMissing = draft.dueAt == null;

  final TextEditingController title;
  final TextEditingController notes;
  DateTime? dueAt;
  TaskPriority priority;
  final bool needsCheck;
  final bool dateMissing;

  TaskDraft read() => TaskDraft(
    title: title.text,
    notes: notes.text,
    dueAt: dueAt,
    priority: priority,
  );

  void dispose() {
    title.dispose();
    notes.dispose();
  }
}

class _DraftEditor extends StatelessWidget {
  const _DraftEditor({
    super.key,
    required this.index,
    required this.fields,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final _DraftFields fields;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  Future<void> _pickDate(BuildContext context) async {
    final now = DateTime.now();
    final initial = fields.dueAt ?? now;
    final day = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (day == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: fields.dueAt == null
          ? const TimeOfDay(hour: 9, minute: 0)
          : TimeOfDay.fromDateTime(initial),
    );
    final chosen = time ?? const TimeOfDay(hour: 9, minute: 0);
    fields.dueAt = DateTime(
      day.year,
      day.month,
      day.day,
      chosen.hour,
      chosen.minute,
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final due = fields.dueAt;
    return Card(
      key: ValueKey('voice-draft-$index'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey('voice-title-$index'),
                    controller: fields.title,
                    maxLength: 200,
                    decoration: InputDecoration(
                      labelText: labels.voiceTaskTitle,
                      counterText: '',
                      errorText: fields.title.text.trim().isEmpty
                          ? labels.voiceTaskTitleRequired
                          : null,
                    ),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                IconButton(
                  key: ValueKey('voice-remove-$index'),
                  tooltip: labels.voiceTaskRemove,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: onRemove,
                ),
              ],
            ),
            if (fields.needsCheck)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.help_outline,
                      size: 18,
                      color: theme.colorScheme.tertiary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(child: Text(labels.voiceTaskCheck)),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  key: ValueKey('voice-due-$index'),
                  icon: Icon(
                    due == null ? Icons.event_outlined : Icons.event_available,
                  ),
                  label: Text(
                    due == null
                        ? labels.voiceTaskChooseDate
                        : DateFormat.yMMMEd(locale).add_Hm().format(due),
                  ),
                  onPressed: () => _pickDate(context),
                ),
                if (due != null)
                  TextButton(
                    onPressed: () {
                      fields.dueAt = null;
                      onChanged();
                    },
                    child: Text(labels.voiceTaskClearDate),
                  ),
              ],
            ),
            if (due == null && fields.dateMissing)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  labels.voiceTaskNeedsDate,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 12),
            Text(labels.voiceTaskPriority, style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            SegmentedButton<TaskPriority>(
              key: ValueKey('voice-priority-$index'),
              segments: [
                for (final priority in TaskPriority.values)
                  ButtonSegment(
                    value: priority,
                    label: Text(taskPriorityLabel(context, priority)),
                  ),
              ],
              selected: {fields.priority},
              onSelectionChanged: (selection) {
                fields.priority = selection.first;
                onChanged();
              },
            ),
            const SizedBox(height: 8),
            TextField(
              key: ValueKey('voice-notes-$index'),
              controller: fields.notes,
              maxLength: 2000,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: labels.voiceTaskNotes,
                counterText: '',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String taskPriorityLabel(BuildContext context, TaskPriority priority) {
  final labels = context.l10n;
  return switch (priority) {
    TaskPriority.low => labels.tasksPriorityLow,
    TaskPriority.normal => labels.tasksPriorityNormal,
    TaskPriority.high => labels.tasksPriorityHigh,
  };
}
