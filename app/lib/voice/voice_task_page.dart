import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../deadlines/deadline_models.dart';
import '../l10n/l10n.dart';
import '../tasks/task_models.dart';
import '../tasks/task_repository.dart';
import 'voice_api.dart';
import 'voice_plan.dart';
import 'voice_recorder.dart';

/// Everything the voice screen needs; only on the user's own dashboard.
class VoiceTasks {
  const VoiceTasks({
    required this.api,
    required this.tasks,
    required this.recorder,
    this.items,
  });

  final VoiceApi api;
  final TaskStore tasks;
  final VoiceRecorder Function() recorder;

  /// The user's items and sections, so spoken dates can go on them.
  final Future<DashboardSnapshot> Function()? items;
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

/// Opens the voice screen. Returns how many entries (tasks, dates and new
/// items) were saved, or null.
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
  bool _saveConflict = false;
  var _drafts = <_DraftFields>[];
  var _newItems = <_NewItemFields>[];
  var _dates = <_DateFields>[];
  DashboardSnapshot? _items;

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
    for (final item in _newItems) {
      item.dispose();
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
      unawaited(_loadItems());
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

  /// Without the items, voice still works for tasks.
  Future<void> _loadItems() async {
    final load = widget.voice.items;
    if (load == null || _items != null) return;
    try {
      final items = await load();
      if (mounted) _items = items;
    } catch (_) {}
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
      final language = Localizations.localeOf(context).languageCode;
      final result = await widget.voice.api.transcribe(
        recording.bytes,
        recording.mimeType,
        language: language,
      );
      if (result.deadlines.isNotEmpty || result.newItems.isNotEmpty) {
        await _loadItems();
      }
      if (!mounted) return;
      _lastRecording = null;
      for (final draft in _drafts) {
        draft.dispose();
      }
      for (final item in _newItems) {
        item.dispose();
      }
      final (newItems, dates) = _suggestions(result);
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
        _newItems = newItems;
        _dates = dates;
        _saveFailed = false;
        _saveConflict = false;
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

  /// Keeps only suggestions that match the user's current items.
  (List<_NewItemFields>, List<_DateFields>) _suggestions(VoiceResult result) {
    final items = _items;
    if (items == null) return (const [], const []);
    bool hasCategory(String templateId) =>
        _sectionsOf(items, templateId).isNotEmpty;
    final newItems = [
      for (final item in result.newItems)
        if (hasCategory(item.templateId)) _NewItemFields(item),
    ];
    final refs = {for (final item in newItems) item.ref};
    final dates = <_DateFields>[];
    for (final date in result.deadlines) {
      final known = _sectionsOf(
        items,
        date.templateId,
      ).any((section) => section.typeId == date.typeId);
      if (!known) continue;
      if (date.instanceId case final id?) {
        if (!items.groups.any((group) => group.id == id && !group.hidden)) {
          continue;
        }
        dates.add(_DateFields(date, 'i:$id'));
      } else if (date.newItemRef case final ref? when refs.contains(ref)) {
        dates.add(_DateFields(date, 'n:$ref'));
      }
    }
    return (newItems, dates);
  }

  bool get _hasEntries =>
      _drafts.isNotEmpty || _newItems.isNotEmpty || _dates.isNotEmpty;

  bool get _ready =>
      _hasEntries &&
      _drafts.every((draft) => draft.title.text.trim().isNotEmpty) &&
      _newItems.every((item) => item.name.text.trim().isNotEmpty) &&
      _dates.every((date) => date.itemKey != null && date.typeId != null);

  VoicePlan? _plan() {
    final items = _items;
    final dates = <VoicePlanDate>[];
    for (final date in _dates) {
      final key = date.itemKey!;
      if (key.startsWith('n:')) {
        dates.add(
          VoicePlanDate.forNewItem(
            newItemRef: key.substring(2),
            typeId: date.typeId!,
            endDate: date.endDate,
          ),
        );
        continue;
      }
      final group = items?.groups
          .where((group) => group.id == key.substring(2))
          .firstOrNull;
      final deadline = group?.deadlines
          .where((deadline) => deadline.typeId == date.typeId)
          .firstOrNull;
      if (deadline == null) return null;
      dates.add(VoicePlanDate.existing(deadline, date.endDate));
    }
    return VoicePlan(
      newItems: [
        for (final item in _newItems)
          VoicePlanItem(
            ref: item.ref,
            templateId: item.templateId,
            name: item.name.text,
          ),
      ],
      deadlines: dates,
      tasks: [for (final draft in _drafts) draft.read()],
    );
  }

  Future<void> _save() async {
    if (!_ready) return;
    final plan = _plan();
    if (plan == null) {
      setState(() => _saveFailed = true);
      return;
    }
    setState(() {
      _saving = true;
      _saveFailed = false;
      _saveConflict = false;
    });
    try {
      final count = await widget.voice.tasks.savePlan(plan);
      if (mounted) Navigator.of(context).pop(count);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveFailed = true;
          _saveConflict =
              error is PostgrestException &&
              (error.code == '40001' || error.code == '23505');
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
        if (!_hasEntries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(labels.voiceNoTasks),
          ),
        if (_newItems.isNotEmpty) _heading(context, labels.voiceNewItemsHeader),
        for (final (index, item) in _newItems.indexed)
          _NewItemEditor(
            key: ObjectKey(item),
            index: index,
            fields: item,
            category: _categoryName(context, item.templateId),
            onChanged: () => setState(() {}),
            onRemove: () => setState(() {
              _newItems = [..._newItems]..remove(item);
              _dates = [
                for (final date in _dates)
                  if (date.itemKey != 'n:${item.ref}') date,
              ];
              item.dispose();
            }),
          ),
        if (_dates.isNotEmpty) _heading(context, labels.voiceDatesHeader),
        for (final (index, date) in _dates.indexed)
          _DateEditor(
            key: ObjectKey(date),
            index: index,
            fields: date,
            items: _itemChoices(context, date.templateId),
            sections: _sectionsOf(_items, date.templateId),
            current: _currentDate(date),
            onChanged: () => setState(() {}),
            onRemove: () => setState(() => _dates = [..._dates]..remove(date)),
          ),
        if (_drafts.isNotEmpty && (_dates.isNotEmpty || _newItems.isNotEmpty))
          _heading(context, labels.voiceTasksHeader),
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
            _saveConflict ? labels.voiceSaveConflict : labels.voiceSaveFailed,
            key: const ValueKey('voice-save-failed'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsetsDirectional.only(top: 20, start: 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  String _categoryName(BuildContext context, String templateId) {
    final language = Localizations.localeOf(context).languageCode;
    final group = _items?.groups
        .where((group) => group.templateId == templateId)
        .firstOrNull;
    return group?.categoryNameFor(language) ?? group?.nameFor(language) ?? '';
  }

  /// The items a date can go on: the user's visible items of that category,
  /// then the new ones being added.
  List<(String, String)> _itemChoices(BuildContext context, String templateId) {
    final labels = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    return [
      for (final group in _items?.groups ?? const <DashboardGroup>[])
        if (group.templateId == templateId && !group.hidden)
          (
            'i:${group.id}',
            group.nameFor(language) ?? group.categoryNameFor(language) ?? '',
          ),
      for (final item in _newItems)
        if (item.templateId == templateId)
          ('n:${item.ref}', labels.voiceNewItemChoice(item.name.text.trim())),
    ];
  }

  DateTime? _currentDate(_DateFields date) {
    final key = date.itemKey;
    if (key == null || !key.startsWith('i:')) return null;
    final group = _items?.groups
        .where((group) => group.id == key.substring(2))
        .firstOrNull;
    return group?.deadlines
        .where((deadline) => deadline.typeId == date.typeId)
        .firstOrNull
        ?.endDate;
  }

  Widget _saveBar(BuildContext context) {
    final labels = context.l10n;
    final ready = _ready;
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

/// The sections of a category (Insurance, Technical inspection...), in order.
List<DashboardDeadline> _sectionsOf(
  DashboardSnapshot? items,
  String templateId,
) =>
    items?.groups
        .where((group) => group.templateId == templateId)
        .firstOrNull
        ?.deadlines ??
    const [];

class _NewItemFields {
  _NewItemFields(VoiceNewItem item)
    : ref = item.ref,
      templateId = item.templateId,
      name = TextEditingController(text: item.name);

  final String ref;
  final String templateId;
  final TextEditingController name;

  void dispose() => name.dispose();
}

class _DateFields {
  _DateFields(VoiceDeadline date, this.itemKey)
    : templateId = date.templateId,
      typeId = date.typeId,
      endDate = date.endDate,
      needsCheck = date.needsCheck;

  final String templateId;

  /// `i:` and the item id for an existing item, `n:` and the ref for a new one.
  String? itemKey;
  String? typeId;
  DateTime endDate;
  final bool needsCheck;
}

class _NewItemEditor extends StatelessWidget {
  const _NewItemEditor({
    super.key,
    required this.index,
    required this.fields,
    required this.category,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final _NewItemFields fields;
  final String category;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    return Card(
      key: ValueKey('voice-new-item-$index'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsetsDirectional.only(top: 20, end: 12),
              child: Icon(Icons.add_box_outlined),
            ),
            Expanded(
              child: TextField(
                key: ValueKey('voice-new-item-name-$index'),
                controller: fields.name,
                maxLength: 60,
                decoration: InputDecoration(
                  labelText: labels.voiceNewItemIn(category),
                  counterText: '',
                  errorText: fields.name.text.trim().isEmpty
                      ? labels.copyNameRequired
                      : null,
                ),
                onChanged: (_) => onChanged(),
              ),
            ),
            IconButton(
              key: ValueKey('voice-new-item-remove-$index'),
              tooltip: labels.copyRemove,
              icon: const Icon(Icons.delete_outline),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _DateEditor extends StatelessWidget {
  const _DateEditor({
    super.key,
    required this.index,
    required this.fields,
    required this.items,
    required this.sections,
    required this.current,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final _DateFields fields;
  final List<(String, String)> items;
  final List<DashboardDeadline> sections;
  final DateTime? current;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  Future<void> _pickDate(BuildContext context) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = await showDatePicker(
      context: context,
      initialDate: fields.endDate.isBefore(today) ? today : fields.endDate,
      firstDate: today,
      lastDate: DateTime(now.year + 30),
    );
    if (day == null) return;
    fields.endDate = day;
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final theme = Theme.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final format = DateFormat.yMMMEd(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final itemKey = items.any((item) => item.$1 == fields.itemKey)
        ? fields.itemKey
        : null;
    final previous = current;
    return Card(
      key: ValueKey('voice-date-$index'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('voice-date-item-$index'),
                    initialValue: itemKey,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: labels.voiceDateItem,
                      errorText: itemKey == null
                          ? labels.voiceDateChooseItem
                          : null,
                    ),
                    items: [
                      for (final (key, name) in items)
                        DropdownMenuItem(
                          value: key,
                          child: Text(name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (value) {
                      fields.itemKey = value;
                      onChanged();
                    },
                  ),
                ),
                IconButton(
                  key: ValueKey('voice-date-remove-$index'),
                  tooltip: labels.voiceTaskRemove,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: onRemove,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: DropdownButtonFormField<String>(
                key: ValueKey('voice-date-section-$index'),
                initialValue:
                    sections.any((section) => section.typeId == fields.typeId)
                    ? fields.typeId
                    : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: labels.voiceDateSection),
                items: [
                  for (final section in sections)
                    DropdownMenuItem(
                      value: section.typeId,
                      child: Text(
                        section.nameFor(language) ?? '',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  fields.typeId = value;
                  onChanged();
                },
              ),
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
                    Expanded(child: Text(labels.voiceDateCheck)),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: ValueKey('voice-date-end-$index'),
                icon: const Icon(Icons.event_available),
                label: Text(
                  labels.voiceDateEnds(format.format(fields.endDate)),
                ),
                onPressed: () => _pickDate(context),
              ),
            ),
            if (previous != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 4, start: 4),
                child: Text(
                  labels.voiceDateReplaces(format.format(previous)),
                  style: theme.textTheme.bodySmall,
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
