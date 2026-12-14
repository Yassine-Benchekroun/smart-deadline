import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';
import 'package:smart_deadline/tasks/task_models.dart';
import 'package:smart_deadline/tasks/task_repository.dart';
import 'package:smart_deadline/voice/voice_api.dart';
import 'package:smart_deadline/voice/voice_recorder.dart';
import 'package:smart_deadline/voice/voice_task_page.dart';

void main() {
  test('allowance and results are read from the server reply', () {
    final usage = VoiceUsage.fromJson({
      'limit_seconds': 300,
      'used_seconds_today': 78,
      'remaining_seconds_today': 222,
      'resets_at': '2026-12-15T00:00:00+00:00',
      'max_recording_seconds': 60,
      'available': true,
    });
    expect(formatVoiceSeconds(usage.remainingSeconds), '3:42');
    expect(usage.recordingSeconds, 60);
    expect(usage.copyWith(remaining: 20).recordingSeconds, 20);
    final result = VoiceResult.fromJson({
      'transcript': 'Payer la facture demain',
      'tasks': [
        {
          'title': 'Payer la facture',
          'due_at': '2026-12-15T08:00:00.000Z',
          'priority': 'high',
          'notes': '',
          'confidence': 0.4,
        },
      ],
      'fallback': false,
      'charged_seconds': 47,
      'used_seconds_today': 125,
      'remaining_seconds_today': 175,
    });
    expect(result.tasks.single.needsCheck, isTrue);
    expect(result.tasks.single.priority, TaskPriority.high);
    expect(result.tasks.single.toJson()['due_at'], '2026-12-15T08:00:00.000Z');
    expect(result.usage.usedSeconds, 125);
  });

  testWidgets('record, review, edit and save only after confirming', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final clock = _Clock();
    final api = _Api(
      usage: _usage(used: 78),
      result: VoiceResult.fromJson({
        'transcript': 'Payer la facture demain et appeler maman',
        'tasks': [
          {
            'title': 'Payer la facture',
            'due_at': '2026-12-15T09:00:00+01:00',
            'priority': 'normal',
            'notes': '',
            'confidence': 0.9,
          },
          {
            'title': 'Appeler maman',
            'due_at': null,
            'priority': 'normal',
            'notes': '',
            'confidence': 0.9,
          },
        ],
        'fallback': false,
        'charged_seconds': 47,
        'used_seconds_today': 125,
        'remaining_seconds_today': 175,
      }),
    );
    final recorder = _Recorder();
    final store = _Store();
    await tester.pumpWidget(_page(api, store, recorder, clock));
    await tester.pumpAndSettle();

    // Before recording: allowance and the "silence counts" warning.
    expect(find.text('3:42 of 5:00 left today'), findsOneWidget);
    expect(
      find.textContaining('including silences and pauses'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pump();
    expect(recorder.permissionAsked, isTrue);
    expect(find.byKey(const ValueKey('voice-stop')), findsOneWidget);

    // The timer counts up and the allowance counts down.
    clock.advance(const Duration(seconds: 12));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('0:12'), findsOneWidget);
    expect(find.text('3:30 of 5:00 left today'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('voice-stop')));
    await tester.pumpAndSettle();
    // The recording is sent whole, untouched.
    expect(api.uploads.single, same(recorder.bytes));
    expect(api.mimeTypes.single, 'audio/mp4');

    expect(find.text('Check your tasks'), findsOneWidget);
    expect(
      find.text('Payer la facture demain et appeler maman'),
      findsOneWidget,
    );
    expect(find.text('This recording used 0:47.'), findsOneWidget);
    expect(find.text('2:55 of 5:00 left today'), findsOneWidget);
    // No date was said for the second task: it is flagged, not invented.
    expect(
      find.text('No clear date was said. Choose one if needed.'),
      findsOneWidget,
    );
    expect(store.created, isEmpty, reason: 'nothing is saved before confirm');

    await tester.enterText(
      find.byKey(const ValueKey('voice-title-0')),
      'Payer la facture Lydec',
    );
    await tester.tap(find.text('High').first);
    await tester.tap(find.byKey(const ValueKey('voice-remove-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('voice-draft-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('voice-save')));
    await tester.pumpAndSettle();
    expect(store.created.single.map((task) => task.toJson()).toList(), [
      {
        'title': 'Payer la facture Lydec',
        'due_at': '2026-12-15T08:00:00.000Z',
        'priority': 'high',
        'notes': '',
      },
    ]);
    expect(store.fromVoice, isTrue);
    expect(find.text('saved:1'), findsOneWidget);
  });

  testWidgets('cancel saves nothing', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _Store();
    await tester.pumpWidget(
      _page(_Api(usage: _usage(used: 0)), store, _Recorder(), _Clock()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('voice-stop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-cancel')));
    await tester.pumpAndSettle();
    expect(store.created, isEmpty);
    expect(find.text('saved:null'), findsOneWidget);
  });

  testWidgets('recording stops by itself at the remaining allowance', (
    tester,
  ) async {
    final clock = _Clock();
    final api = _Api(usage: _usage(used: 290));
    final recorder = _Recorder();
    await tester.pumpWidget(_page(api, _Store(), recorder, clock));
    await tester.pumpAndSettle();
    expect(find.text('0:10 of 5:00 left today'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pump();
    clock.advance(const Duration(seconds: 9, milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(recorder.stopped, isTrue);
    expect(api.uploads, hasLength(1));
  });

  testWidgets('at the daily limit the button is disabled until tomorrow', (
    tester,
  ) async {
    final api = _Api(
      usage: VoiceUsage(
        limitSeconds: 300,
        usedSeconds: 300,
        remainingSeconds: 0,
        resetsAt: DateTime(2026, 12, 15),
        available: false,
        code: VoiceApi.dailyLimit,
      ),
    );
    final recorder = _Recorder();
    await tester.pumpWidget(_page(api, _Store(), recorder, _Clock()));
    await tester.pumpAndSettle();
    expect(find.text('5:00 / 5:00 used today'), findsOneWidget);
    expect(find.textContaining('available again tomorrow'), findsOneWidget);
    final button = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('voice-record')),
    );
    expect(button.onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pump();
    expect(recorder.permissionAsked, isFalse);
  });

  testWidgets('a 429 after recording shows the limit and the new allowance', (
    tester,
  ) async {
    final api = _Api(
      usage: _usage(used: 250),
      error: VoiceException(
        VoiceApi.dailyLimit,
        usage: _usage(used: 300, remaining: 0),
      ),
    );
    await tester.pumpWidget(_page(api, _Store(), _Recorder(), _Clock()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('voice-stop')));
    await tester.pumpAndSettle();
    expect(find.text('5:00 / 5:00 used today'), findsOneWidget);
    expect(find.textContaining('available again tomorrow'), findsOneWidget);
  });

  testWidgets('a refused microphone shows how to allow it', (tester) async {
    final recorder = _Recorder(allow: false);
    await tester.pumpWidget(
      _page(_Api(usage: _usage(used: 0)), _Store(), recorder, _Clock()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Microphone access is off'), findsOneWidget);
    expect(find.byKey(const ValueKey('voice-retry')), findsOneWidget);
    expect(recorder.started, isFalse);
  });

  testWidgets('an unsupported device explains it gracefully', (tester) async {
    await tester.pumpWidget(
      _page(
        _Api(usage: _usage(used: 0)),
        _Store(),
        _Recorder(supported: false),
        _Clock(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('not available on this device'), findsOneWidget);
    expect(find.byKey(const ValueKey('voice-record')), findsNothing);
  });

  testWidgets('when extraction is unavailable the transcript is editable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _Store();
    final api = _Api(
      usage: _usage(used: 0),
      result: VoiceResult.fromJson({
        'transcript': 'Appeler le garage lundi',
        'tasks': <Object>[],
        'fallback': true,
        'charged_seconds': 6,
        'used_seconds_today': 6,
        'remaining_seconds_today': 294,
      }),
    );
    await tester.pumpWidget(_page(api, store, _Recorder(), _Clock()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('voice-stop')));
    await tester.pumpAndSettle();
    expect(
      find.text('Smart extraction is temporarily unavailable'),
      findsOneWidget,
    );
    final title = tester.widget<TextField>(
      find.byKey(const ValueKey('voice-title-0')),
    );
    expect(title.controller!.text, 'Appeler le garage lundi');
    await tester.enterText(
      find.byKey(const ValueKey('voice-title-0')),
      'Appeler le garage',
    );
    await tester.tap(find.byKey(const ValueKey('voice-save')));
    await tester.pumpAndSettle();
    expect(store.created.single.single.title, 'Appeler le garage');
    expect(store.created.single.single.dueAt, isNull);
  });

  testWidgets('a failed transcription offers a retry with the same audio', (
    tester,
  ) async {
    final api = _Api(
      usage: _usage(used: 0),
      error: const VoiceException(VoiceApi.transcriptionFailed),
    );
    await tester.pumpWidget(_page(api, _Store(), _Recorder(), _Clock()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-record')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('voice-stop')));
    await tester.pumpAndSettle();
    expect(find.textContaining('not counted'), findsOneWidget);
    api.error = null;
    await tester.tap(find.byKey(const ValueKey('voice-retry')));
    await tester.pumpAndSettle();
    expect(api.uploads, hasLength(2));
    expect(api.uploads[1], same(api.uploads[0]));
    expect(find.text('Check your tasks'), findsOneWidget);
  });

  testWidgets('the home screen lists My tasks and opens voice', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _Store(
      tasks: [
        UserTask(
          id: 't1',
          title: 'Payer la facture',
          priority: TaskPriority.high,
          dueAt: DateTime(2026, 12, 15, 9),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: DeadlineDashboard(
          repository: _Deadlines(),
          voice: VoiceTasks(
            api: _Api(usage: _usage(used: 0)),
            tasks: store,
            recorder: _Recorder.new,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('My tasks'), findsOneWidget);
    expect(find.text('Payer la facture'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(store.done, ['t1']);

    await tester.tap(find.byKey(const ValueKey('voice-open')));
    await tester.pumpAndSettle();
    expect(find.text('Add tasks by voice'), findsWidgets);
    expect(find.text('5:00 of 5:00 left today'), findsOneWidget);
  });
}

VoiceUsage _usage({required int used, int? remaining}) => VoiceUsage(
  limitSeconds: 300,
  usedSeconds: used,
  remainingSeconds: remaining ?? 300 - used,
  resetsAt: DateTime(2026, 12, 15),
);

Widget _page(_Api api, _Store store, _Recorder recorder, _Clock clock) =>
    MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Builder(
        builder: (context) => _Launcher(
          voice: VoiceTasks(api: api, tasks: store, recorder: () => recorder),
          clock: clock,
        ),
      ),
    );

class _Launcher extends StatefulWidget {
  const _Launcher({required this.voice, required this.clock});
  final VoiceTasks voice;
  final _Clock clock;

  @override
  State<_Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<_Launcher> {
  String result = 'pending';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final saved = await Navigator.of(context).push<int>(
        MaterialPageRoute(
          builder: (_) =>
              VoiceTaskPage(voice: widget.voice, now: widget.clock.now),
        ),
      );
      if (mounted) setState(() => result = 'saved:$saved');
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: Text(result));
}

class _Clock {
  DateTime _now = DateTime(2026, 12, 14, 10);
  DateTime now() => _now;
  void advance(Duration by) => _now = _now.add(by);
}

class _Api implements VoiceApi {
  _Api({required this.usage, this.result, this.error});

  VoiceUsage usage;
  VoiceResult? result;
  VoiceException? error;
  final uploads = <Uint8List>[];
  final mimeTypes = <String>[];

  @override
  Future<VoiceUsage> status() async => usage;

  @override
  Future<VoiceResult> transcribe(Uint8List audio, String mimeType) async {
    uploads.add(audio);
    mimeTypes.add(mimeType);
    if (error case final failure?) throw failure;
    return result ??
        VoiceResult.fromJson({
          'transcript': 'Call the bank',
          'tasks': [
            {
              'title': 'Call the bank',
              'due_at': null,
              'priority': 'normal',
              'notes': '',
              'confidence': 1,
            },
          ],
          'fallback': false,
          'charged_seconds': 3,
          'used_seconds_today': usage.usedSeconds + 3,
          'remaining_seconds_today': usage.remainingSeconds - 3,
        });
  }
}

class _Recorder implements VoiceRecorder {
  _Recorder({this.allow = true, this.supported = true});

  final bool allow;
  final bool supported;
  final bytes = Uint8List.fromList(List.filled(512, 7));
  bool permissionAsked = false;
  bool started = false;
  bool stopped = false;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> requestPermission() async {
    permissionAsked = true;
    return allow;
  }

  @override
  Future<void> start() async => started = true;

  @override
  Future<VoiceRecording?> stop() async {
    stopped = true;
    return VoiceRecording(bytes, 'audio/mp4');
  }

  @override
  Future<void> cancel() async {}

  @override
  Future<void> dispose() async {}
}

class _Store implements TaskStore {
  _Store({List<UserTask>? tasks}) : tasks = tasks ?? [];

  final List<UserTask> tasks;
  final created = <List<TaskDraft>>[];
  final done = <String>[];
  bool? fromVoice;

  @override
  Future<List<UserTask>> load() async => tasks;

  @override
  Future<int> create(List<TaskDraft> drafts, {bool fromVoice = false}) async {
    created.add(drafts);
    this.fromVoice = fromVoice;
    return drafts.length;
  }

  @override
  Future<void> setDone(String id, bool done) async => this.done.add(id);

  @override
  Future<void> delete(String id) async {}
}

class _Deadlines implements DeadlineRepository {
  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async =>
      DashboardSnapshot(today: DateTime.utc(2026, 12, 14), groups: const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
