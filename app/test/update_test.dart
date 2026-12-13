import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/app/smart_deadline_app.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';
import 'package:smart_deadline/update/app_update.dart';
import 'package:smart_deadline/update/updates_page.dart';

const _repo = 'owner/app';

Map<String, Object?> _json({
  String tag = 'build-3',
  List<Map<String, Object?>>? assets,
  bool prerelease = false,
}) => {
  'tag_name': tag,
  'name': 'Version 0.1.2',
  'draft': false,
  'prerelease': prerelease,
  'body': 'Fixed things',
  'assets':
      assets ??
      [
        {
          'name': 'app-debug.apk',
          'size': 1200,
          'browser_download_url':
              'https://github.com/$_repo/releases/download/$tag/app-debug.apk',
        },
      ],
};

final _release = _build(3);

class _Source implements ReleaseSource {
  AppRelease? next;
  List<AppRelease> older = const [];
  Object? error;
  int calls = 0;

  @override
  Future<List<AppRelease>> releases() async {
    calls++;
    if (error case final error?) throw error;
    return [?next, ...older];
  }
}

class _Seen implements SeenReleaseStore {
  Set<int>? stored;

  @override
  Future<Set<int>?> load() async => stored;

  @override
  Future<void> save(Set<int> builds) async => stored = {...builds};
}

AppRelease _build(int build, {String notes = '', bool apk = true}) =>
    AppRelease(
      buildNumber: build,
      name: 'Version $build',
      notes: notes,
      apkUrl: apk
          ? Uri.parse('https://github.com/owner/app/releases/download/b/a.apk')
          : null,
      apkSize: apk ? 4 : 0,
    );

class _Platform implements UpdatePlatform {
  _Platform(this.directory);

  final Directory directory;
  int installed = 2;
  bool allowed = true;
  int permissionPrompts = 0;
  final installs = <String>[];

  @override
  Future<int> installedBuild() async => installed;

  @override
  Future<bool> canInstall() async => allowed;

  @override
  Future<void> openInstallPermission() async => permissionPrompts++;

  @override
  Future<File> apkFile(int buildNumber) async =>
      File('${directory.path}/smart-deadline-$buildNumber.apk');

  @override
  Future<void> install(File apk) async => installs.add(apk.path);
}

void main() {
  group('GitHubReleaseSource.parseRelease', () {
    test('reads the build number from the end of the tag', () {
      final release = GitHubReleaseSource.parseRelease(_repo, _json())!;
      expect(release.buildNumber, 3);
      expect(release.name, 'Version 0.1.2');
      expect(release.apkSize, 1200);
      expect(release.apkUrl!.host, 'github.com');
      expect(release.notes, 'Fixed things');
      expect(
        GitHubReleaseSource.parseRelease(
          _repo,
          _json(tag: 'v0.1.4+12'),
        )!.buildNumber,
        12,
      );
    });

    test('lists a release without one APK from this repo but never '
        'installs it', () {
      expect(
        GitHubReleaseSource.parseRelease(_repo, _json(tag: 'latest')),
        isNull,
      );
      expect(
        GitHubReleaseSource.parseRelease(_repo, _json(prerelease: true)),
        isNull,
      );
      expect(
        GitHubReleaseSource.parseRelease(_repo, _json(assets: []))!.installable,
        isFalse,
      );
      expect(
        GitHubReleaseSource.parseRelease(
          _repo,
          _json(
            assets: [
              {
                'name': 'app.apk',
                'size': 10,
                'browser_download_url': 'https://github.com/someone/else/releases/download/b/app.apk',
              },
            ],
          ),
        )!.installable,
        isFalse,
      );
      expect(
        GitHubReleaseSource.parseRelease(
          _repo,
          _json(
            assets: [
              {
                'name': 'app.apk',
                'size': 10,
                'browser_download_url':
                    'http://github.com/$_repo/releases/download/b/app.apk',
              },
            ],
          ),
        )!.installable,
        isFalse,
      );
      expect(GitHubReleaseSource.parseRelease(_repo, 'nope'), isNull);
    });

    test('sorts the release list newest first', () {
      final list = GitHubReleaseSource.parseReleases(_repo, [
        _json(tag: 'build-2'),
        _json(tag: 'build-5'),
        _json(tag: 'draft-9')..['draft'] = true,
        _json(tag: 'build-4'),
      ]);
      expect(list.map((r) => r.buildNumber), [5, 4, 2]);
    });
  });

  group('AppUpdater', () {
    late Directory directory;
    late _Source source;
    late _Platform platform;
    late List<Uri> downloads;
    late DateTime now;

    AppUpdater updater({bool failDownload = false, _Seen? seen}) => AppUpdater(
      source: source,
      platform: platform,
      seen: seen,
      clock: () => now,
      download: (url, target, size, onProgress) async {
        downloads.add(url);
        if (failDownload) throw const HttpException('offline');
        onProgress(0.5);
        target.writeAsBytesSync(List.filled(size, 1));
        onProgress(1);
      },
    );

    setUp(() {
      directory = Directory.systemTemp.createTempSync('update-test');
      source = _Source();
      platform = _Platform(directory);
      downloads = [];
      now = DateTime(2026, 12, 13, 12);
    });

    tearDown(() => directory.deleteSync(recursive: true));

    test('lights up only for a newer build', () async {
      final subject = updater();
      source.next = _release;
      await subject.check();
      expect(subject.status, UpdateStatus.available);
      expect(subject.hasUpdate, isTrue);

      platform.installed = 3;
      final current = updater();
      await current.check();
      expect(current.status, UpdateStatus.upToDate);
      expect(current.hasUpdate, isFalse);

      source.next = _build(4, apk: false);
      final noApk = updater();
      platform.installed = 2;
      await noApk.check();
      expect(noApk.status, UpdateStatus.upToDate);
      expect(noApk.releases, hasLength(1));

      source.next = null;
      final none = updater();
      await none.check();
      expect(none.status, UpdateStatus.upToDate);
    });

    test('spaces out automatic checks but not taps', () async {
      final subject = updater();
      await subject.check();
      await subject.check();
      expect(source.calls, 1);
      await subject.check(force: true);
      expect(source.calls, 2);
      now = now.add(AppUpdater.recheckAfter);
      await subject.check();
      expect(source.calls, 3);
    });

    test('a failed check stays dark and can be retried', () async {
      final subject = updater();
      source.error = const SocketException('offline');
      await subject.check();
      expect(subject.status, UpdateStatus.failed);
      expect(subject.hasUpdate, isFalse);

      source
        ..error = null
        ..next = _release;
      await subject.check(force: true);
      expect(subject.status, UpdateStatus.available);
    });

    test('downloads the APK and opens the installer', () async {
      final subject = updater();
      source.next = _release;
      await subject.check();
      final progress = <double?>[];
      subject.addListener(() => progress.add(subject.progress));

      await subject.update();
      expect(downloads, [_release.apkUrl]);
      expect(progress, containsAllInOrder([0.0, 0.5, 1.0]));
      expect(platform.installs, ['${directory.path}/smart-deadline-3.apk']);
      expect(subject.status, UpdateStatus.installing);

      // The user closed the installer without updating: the button stays lit
      // and a second tap reuses the finished download.
      await subject.resumed();
      expect(subject.status, UpdateStatus.available);
      await subject.update();
      expect(downloads, hasLength(1));
      expect(platform.installs, hasLength(2));
    });

    test('asks once for install permission before downloading', () async {
      final subject = updater();
      source.next = _release;
      platform.allowed = false;
      await subject.check();
      await subject.update();
      expect(subject.status, UpdateStatus.needsPermission);
      expect(platform.permissionPrompts, 1);
      expect(downloads, isEmpty);

      platform.allowed = true;
      await subject.resumed();
      expect(subject.status, UpdateStatus.available);
      await subject.update();
      expect(platform.installs, hasLength(1));
    });

    test('turns off after the new build is installed', () async {
      source.next = _release;
      final before = updater();
      await before.check();
      expect(before.hasUpdate, isTrue);

      // Android restarts the app after installing build 3.
      platform.installed = 3;
      final after = updater();
      await after.check();
      expect(after.hasUpdate, isFalse);
    });

    test('a failed download keeps the update on offer', () async {
      final subject = updater(failDownload: true);
      source.next = _release;
      await subject.check();
      await subject.update();
      expect(subject.status, UpdateStatus.failed);
      expect(subject.hasUpdate, isTrue);
      expect(platform.installs, isEmpty);
    });
  });

  group('release read marks', () {
    test('only versions after the first install start unread, and opening '
        'one marks it read', () async {
      final directory = Directory.systemTemp.createTempSync('update-seen');
      addTearDown(() => directory.deleteSync(recursive: true));
      final source = _Source()..older = [_build(2), _build(1)];
      final platform = _Platform(directory)..installed = 2;
      final seen = _Seen();
      final first = AppUpdater(source: source, platform: platform, seen: seen);
      await first.check();
      expect(seen.stored, {1});
      expect(first.isUnread(_build(1)), isFalse);
      expect(first.isUnread(_build(2)), isTrue);

      await first.markRead(_build(2));
      expect(seen.stored, {1, 2});
      expect(first.unreadCount, 0);

      // Build 3 is published and installed: its notes are new.
      source.next = _build(3, notes: '## New features\n- Faster');
      platform.installed = 3;
      final later = AppUpdater(source: source, platform: platform, seen: seen);
      await later.check();
      expect(later.unreadCount, 1);
      expect(later.isUnread(_build(3)), isTrue);
      expect(later.hasUpdate, isFalse);
    });
  });

  group('update button', () {
    testWidgets('is dark when current and lit when an update exists', (
      tester,
    ) async {
      final directory = Directory.systemTemp.createTempSync('update-widget');
      addTearDown(() => directory.deleteSync(recursive: true));
      final source = _Source();
      final platform = _Platform(directory)..installed = 3;
      final subject = AppUpdater(source: source, platform: platform);

      await tester.pumpWidget(SmartDeadlineApp(updater: subject));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('No update available'), findsOneWidget);
      InkWell ink() => tester.widget<InkWell>(
        find.descendant(
          of: find.byKey(const ValueKey('update-button')),
          matching: find.byType(InkWell),
        ),
      );
      expect(ink().onTap, isNull);
      final corner = tester.getCenter(
        find.byKey(const ValueKey('update-button')),
      );
      expect(corner.dx, lessThan(100));

      source.next = _build(4);
      await subject.check(force: true);
      await tester.pumpAndSettle();
      expect(ink().onTap, isNotNull);
      expect(
        find.bySemanticsLabel('A new version is ready. Tap to update.'),
        findsOneWidget,
      );
    });

    testWidgets('is absent when updates are not configured', (tester) async {
      await tester.pumpWidget(const SmartDeadlineApp());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update-button')), findsNothing);
    });
  });

  testWidgets('the updates panel highlights unread versions and opens notes', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('update-panel');
    addTearDown(() => directory.deleteSync(recursive: true));
    final source = _Source()
      ..next = _build(3, notes: '## New features\n- Faster calendar')
      ..older = [_build(2), _build(1)];
    final platform = _Platform(directory)..installed = 3;
    final seen = _Seen()..stored = {1, 2};
    final subject = AppUpdater(source: source, platform: platform, seen: seen);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: UpdateScope(updater: subject, child: const UpdatesTile()),
        ),
      ),
    );
    await subject.check();
    await tester.pumpAndSettle();
    expect(find.text('1 new'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('updates-tile')));
    await tester.pumpAndSettle();
    Card card(int build) =>
        tester.widget<Card>(find.byKey(ValueKey('release-$build')));
    expect(card(3).color, const Color(0xFFFFECB3));
    expect(card(2).color, isNull);
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('release-2')),
        matching: find.byType(Opacity),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Version 3'));
    await tester.pumpAndSettle();
    expect(find.text('New features'), findsOneWidget);
    expect(find.text('Faster calendar'), findsOneWidget);
    expect(seen.stored, {1, 2, 3});

    // Read versions can still be opened.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(card(3).color, isNull);
    await tester.tap(find.text('Version 1'));
    await tester.pumpAndSettle();
    expect(
      find.text('No description was written for this version.'),
      findsOneWidget,
    );
  });
}
