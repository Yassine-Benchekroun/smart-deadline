import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A published version of the app, with its release notes.
@immutable
class AppRelease {
  const AppRelease({
    required this.buildNumber,
    required this.name,
    this.apkUrl,
    this.apkSize = 0,
    this.notes = '',
    this.publishedAt,
  });

  /// The Android version code (the number after `+` in pubspec.yaml).
  final int buildNumber;
  final String name;

  /// Null when the release has no usable APK. It is then listed in the
  /// updates panel but never offered as an update.
  final Uri? apkUrl;
  final int apkSize;

  /// What is new and what was fixed, as written on the release.
  final String notes;
  final DateTime? publishedAt;

  bool get installable => apkUrl != null && apkSize > 0;
}

/// Where published releases are looked up.
abstract interface class ReleaseSource {
  /// Published releases, newest build first.
  Future<List<AppRelease>> releases();
}

/// Remembers which releases this phone has opened in the updates panel.
abstract interface class SeenReleaseStore {
  /// Null before the first save on this phone.
  Future<Set<int>?> load();
  Future<void> save(Set<int> builds);
}

/// Reads the GitHub Releases of a public repository.
///
/// A release tag must end with the build number, for example `build-7`. To be
/// offered as an update, a release must carry exactly one `.apk` file. The
/// release description is shown as its notes.
class GitHubReleaseSource implements ReleaseSource {
  GitHubReleaseSource(this.repository, {HttpClient Function()? client})
    : _client = client ?? HttpClient.new;

  /// `owner/name`.
  final String repository;
  final HttpClient Function() _client;

  @override
  Future<List<AppRelease>> releases() async {
    final client = _client()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(
        Uri.https('api.github.com', '/repos/$repository/releases', {
          'per_page': '30',
        }),
      );
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'smart-deadline-app');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Release lookup failed (${response.statusCode})');
      }
      return parseReleases(repository, jsonDecode(body));
    } finally {
      client.close(force: true);
    }
  }

  /// Usable releases, newest build first, one per build number.
  static List<AppRelease> parseReleases(String repository, Object? json) {
    if (json is! List) return const [];
    final byBuild = <int, AppRelease>{};
    for (final entry in json) {
      final release = parseRelease(repository, entry);
      if (release == null) continue;
      final existing = byBuild[release.buildNumber];
      if (existing == null || (!existing.installable && release.installable)) {
        byBuild[release.buildNumber] = release;
      }
    }
    return byBuild.values.toList()
      ..sort((a, b) => b.buildNumber.compareTo(a.buildNumber));
  }

  /// Returns null when the release is not a published app version.
  static AppRelease? parseRelease(String repository, Object? json) {
    if (json is! Map<String, Object?>) return null;
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = json['tag_name'];
    if (tag is! String) return null;
    final number = RegExp(r'(\d+)$').firstMatch(tag.trim())?.group(1);
    final buildNumber = number == null ? null : int.tryParse(number);
    if (buildNumber == null || buildNumber <= 0) return null;

    final name = json['name'];
    final body = json['body'];
    final published = json['published_at'];
    final release = AppRelease(
      buildNumber: buildNumber,
      name: name is String && name.trim().isNotEmpty ? name.trim() : tag,
      notes: body is String ? body.replaceAll('\r\n', '\n').trim() : '',
      publishedAt: published is String
          ? DateTime.tryParse(published)?.toLocal()
          : null,
    );

    final assets = json['assets'];
    if (assets is! List) return release;
    final apks = assets
        .whereType<Map<String, Object?>>()
        .where(
          (asset) =>
              asset['name'] is String &&
              (asset['name'] as String).toLowerCase().endsWith('.apk'),
        )
        .toList();
    if (apks.length != 1) return release;
    final apk = apks.single;
    final url = Uri.tryParse('${apk['browser_download_url']}');
    final size = apk['size'];
    // Only download from this repository's release files.
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.startsWith('/$repository/releases/download/') ||
        size is! int ||
        size <= 0) {
      return release;
    }
    return AppRelease(
      buildNumber: buildNumber,
      name: release.name,
      apkUrl: url,
      apkSize: size,
      notes: release.notes,
      publishedAt: release.publishedAt,
    );
  }
}

/// Keeps the opened release numbers in platform secure storage.
class SecureSeenReleaseStore implements SeenReleaseStore {
  const SecureSeenReleaseStore();

  static const _key = 'smart-deadline:update:seen-builds';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<Set<int>?> load() async {
    final value = await _storage.read(key: _key);
    if (value == null) return null;
    return {for (final part in value.split(',')) ?int.tryParse(part)};
  }

  @override
  Future<void> save(Set<int> builds) =>
      _storage.write(key: _key, value: (builds.toList()..sort()).join(','));
}

/// The Android side: installed version, storage and the system installer.
abstract interface class UpdatePlatform {
  Future<int> installedBuild();
  Future<bool> canInstall();
  Future<void> openInstallPermission();
  Future<File> apkFile(int buildNumber);
  Future<void> install(File apk);
}

class AndroidUpdatePlatform implements UpdatePlatform {
  static const _channel = MethodChannel('ma.smartdeadline.app/update');

  @override
  Future<int> installedBuild() async =>
      (await _channel.invokeMethod<int>('installedBuild'))!;

  @override
  Future<bool> canInstall() async =>
      (await _channel.invokeMethod<bool>('canInstall'))!;

  @override
  Future<void> openInstallPermission() =>
      _channel.invokeMethod<void>('openInstallPermission');

  @override
  Future<File> apkFile(int buildNumber) async {
    final directory = Directory(
      (await _channel.invokeMethod<String>('updateDirectory'))!,
    );
    // Keep only the file being downloaded now.
    if (directory.existsSync()) {
      for (final old in directory.listSync().whereType<File>()) {
        if (!old.path.endsWith('smart-deadline-$buildNumber.apk')) {
          old.deleteSync();
        }
      }
    } else {
      directory.createSync(recursive: true);
    }
    return File('${directory.path}/smart-deadline-$buildNumber.apk');
  }

  @override
  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('install', {'path': apk.path});
}

/// Downloads a file and reports progress from 0 to 1.
typedef Downloader = Future<void> Function(
  Uri url,
  File target,
  int expectedSize,
  void Function(double progress) onProgress,
);

Future<void> httpDownload(
  Uri url,
  File target,
  int expectedSize,
  void Function(double progress) onProgress,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  final partial = File('${target.path}.part');
  try {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.userAgentHeader, 'smart-deadline-app');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Download failed (${response.statusCode})');
    }
    final sink = partial.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        received += chunk.length;
        sink.add(chunk);
        onProgress((received / expectedSize).clamp(0, 1).toDouble());
      }
    } finally {
      await sink.close();
    }
    if (received != expectedSize) {
      throw const HttpException('Download was incomplete');
    }
    await partial.rename(target.path);
  } catch (_) {
    if (partial.existsSync()) partial.deleteSync();
    rethrow;
  } finally {
    client.close(force: true);
  }
}

enum UpdateStatus {
  /// Not checked yet, or the check is running.
  checking,

  /// The installed app is the newest published build.
  upToDate,

  /// A newer build is published. The button lights up.
  available,
  downloading,

  /// The user must allow this app to install updates, once.
  needsPermission,

  /// The Android installer is on screen.
  installing,

  /// The last check or download failed.
  failed,
}

/// Holds the update button state, the release list and which releases this
/// phone has opened, and runs check, download and install.
class AppUpdater extends ChangeNotifier {
  AppUpdater({
    required this._source,
    required this._platform,
    this._seen,
    this._download = httpDownload,
    this._clock = DateTime.now,
  });

  final ReleaseSource _source;
  final UpdatePlatform _platform;
  final SeenReleaseStore? _seen;
  final Downloader _download;
  final DateTime Function() _clock;

  /// Automatic checks are spaced out to stay inside GitHub's free limits.
  static const recheckAfter = Duration(minutes: 15);

  UpdateStatus _status = UpdateStatus.checking;
  UpdateStatus get status => _status;

  /// The newest installable build above the installed one, if any.
  AppRelease? _release;
  AppRelease? get release => _release;

  List<AppRelease> _releases = const [];

  /// Every published version, newest first.
  List<AppRelease> get releases => _releases;

  double? _progress;
  double? get progress => _progress;

  int? _installed;
  int? get installedBuild => _installed;

  Set<int>? _opened;
  DateTime? _lastCheck;
  bool _busy = false;

  bool get hasUpdate => switch (_status) {
    UpdateStatus.available ||
    UpdateStatus.downloading ||
    UpdateStatus.needsPermission ||
    UpdateStatus.installing => true,
    _ => _status == UpdateStatus.failed && _release != null,
  };

  /// True until the release has been opened in the updates panel.
  bool isUnread(AppRelease release) =>
      !(_opened ?? const {}).contains(release.buildNumber);

  int get unreadCount => _releases.where(isUnread).length;

  /// Marks a release as read on this phone.
  Future<void> markRead(AppRelease release) async {
    final opened = {...?_opened, release.buildNumber};
    if (opened.length == _opened?.length) return;
    _opened = opened;
    notifyListeners();
    try {
      await _seen?.save(opened);
    } catch (_) {
      // Read marks are a convenience; a failed save only shows it again.
    }
  }

  /// Checks for a newer build. Without [force], recent checks are reused.
  Future<void> check({bool force = false}) async {
    if (_busy) return;
    final last = _lastCheck;
    if (!force && last != null && _clock().difference(last) < recheckAfter) {
      return;
    }
    _busy = true;
    if (_release == null) _set(UpdateStatus.checking);
    try {
      final installed = _installed ??= await _platform.installedBuild();
      final releases = await _source.releases();
      _lastCheck = _clock();
      await _loadOpened(installed, releases);
      _releases = releases;
      _release = releases
          .where((r) => r.installable && r.buildNumber > installed)
          .firstOrNull;
      _set(_release == null ? UpdateStatus.upToDate : UpdateStatus.available);
    } catch (_) {
      _set(UpdateStatus.failed);
    } finally {
      _busy = false;
    }
  }

  // On a phone's first check, versions up to the installed one are history
  // the user already has. Only versions released after that are unread.
  Future<void> _loadOpened(int installed, List<AppRelease> releases) async {
    if (_opened != null) return;
    Set<int>? stored;
    try {
      stored = await _seen?.load();
    } catch (_) {}
    if (stored != null) {
      _opened = stored;
      return;
    }
    _opened = {
      for (final release in releases)
        if (release.buildNumber < installed) release.buildNumber,
    };
    try {
      await _seen?.save(_opened!);
    } catch (_) {}
  }

  /// Downloads the newest build and opens the Android installer.
  Future<void> update() async {
    final release = _release;
    if (_busy || release == null || !release.installable) return;
    _busy = true;
    try {
      if (!await _platform.canInstall()) {
        _set(UpdateStatus.needsPermission);
        await _platform.openInstallPermission();
        return;
      }
      final apk = await _platform.apkFile(release.buildNumber);
      if (!apk.existsSync() || apk.lengthSync() != release.apkSize) {
        _progress = 0;
        _set(UpdateStatus.downloading);
        await _download(release.apkUrl!, apk, release.apkSize, (value) {
          _progress = value;
          notifyListeners();
        });
      }
      _progress = null;
      _set(UpdateStatus.installing);
      await _platform.install(apk);
    } catch (_) {
      _progress = null;
      _set(UpdateStatus.failed);
    } finally {
      _busy = false;
    }
  }

  /// Called when the app comes back to the screen, for example after the
  /// installer or the permission page was closed without updating.
  Future<void> resumed() async {
    if (_busy) return;
    if (_status == UpdateStatus.installing ||
        _status == UpdateStatus.needsPermission) {
      _set(UpdateStatus.available);
    }
    await check();
  }

  void _set(UpdateStatus status) {
    _status = status;
    notifyListeners();
  }
}

/// Makes the app's [AppUpdater] reachable from any screen, such as Settings.
class UpdateScope extends InheritedWidget {
  const UpdateScope({super.key, required this.updater, required super.child});

  final AppUpdater updater;

  static AppUpdater? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UpdateScope>()?.updater;

  @override
  bool updateShouldNotify(UpdateScope oldWidget) =>
      updater != oldWidget.updater;
}
