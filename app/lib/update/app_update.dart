import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A published APK that is newer or older than the installed build.
@immutable
class AppRelease {
  const AppRelease({
    required this.buildNumber,
    required this.name,
    required this.apkUrl,
    required this.apkSize,
  });

  /// The Android version code (the number after `+` in pubspec.yaml).
  final int buildNumber;
  final String name;
  final Uri apkUrl;
  final int apkSize;
}

/// Where the latest published release is looked up.
abstract interface class ReleaseSource {
  Future<AppRelease?> latest();
}

/// Reads the newest GitHub Release of a public repository.
///
/// The release tag must end with the build number, for example `build-7`.
/// The release must carry exactly one `.apk` file.
class GitHubReleaseSource implements ReleaseSource {
  GitHubReleaseSource(this.repository, {HttpClient Function()? client})
    : _client = client ?? HttpClient.new;

  /// `owner/name`.
  final String repository;
  final HttpClient Function() _client;

  @override
  Future<AppRelease?> latest() async {
    final client = _client()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(
        Uri.https('api.github.com', '/repos/$repository/releases/latest'),
      );
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'smart-deadline-app');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await response.transform(utf8.decoder).join();
      // 404 means nothing has been published yet.
      if (response.statusCode == HttpStatus.notFound) return null;
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Release lookup failed (${response.statusCode})');
      }
      return parseRelease(repository, jsonDecode(body));
    } finally {
      client.close(force: true);
    }
  }

  /// Returns null when the release is not a usable app update.
  static AppRelease? parseRelease(String repository, Object? json) {
    if (json is! Map<String, Object?>) return null;
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = json['tag_name'];
    if (tag is! String) return null;
    final number = RegExp(r'(\d+)$').firstMatch(tag.trim())?.group(1);
    final buildNumber = number == null ? null : int.tryParse(number);
    if (buildNumber == null || buildNumber <= 0) return null;

    final assets = json['assets'];
    if (assets is! List) return null;
    final apks = assets
        .whereType<Map<String, Object?>>()
        .where(
          (asset) =>
              asset['name'] is String &&
              (asset['name'] as String).toLowerCase().endsWith('.apk'),
        )
        .toList();
    if (apks.length != 1) return null;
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
      return null;
    }
    final name = json['name'];
    return AppRelease(
      buildNumber: buildNumber,
      name: name is String && name.trim().isNotEmpty ? name.trim() : tag,
      apkUrl: url,
      apkSize: size,
    );
  }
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

/// Holds the update button state and runs check, download and install.
class AppUpdater extends ChangeNotifier {
  AppUpdater({
    required this._source,
    required this._platform,
    this._download = httpDownload,
    this._clock = DateTime.now,
  });

  final ReleaseSource _source;
  final UpdatePlatform _platform;
  final Downloader _download;
  final DateTime Function() _clock;

  /// Automatic checks are spaced out to stay inside GitHub's free limits.
  static const recheckAfter = Duration(minutes: 15);

  UpdateStatus _status = UpdateStatus.checking;
  UpdateStatus get status => _status;

  AppRelease? _release;
  AppRelease? get release => _release;

  double? _progress;
  double? get progress => _progress;

  int? _installed;
  DateTime? _lastCheck;
  bool _busy = false;

  bool get hasUpdate => switch (_status) {
    UpdateStatus.available ||
    UpdateStatus.downloading ||
    UpdateStatus.needsPermission ||
    UpdateStatus.installing => true,
    _ => _status == UpdateStatus.failed && _release != null,
  };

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
      _installed ??= await _platform.installedBuild();
      final latest = await _source.latest();
      _lastCheck = _clock();
      if (latest != null && latest.buildNumber > _installed!) {
        _release = latest;
        _set(UpdateStatus.available);
      } else {
        _release = null;
        _set(UpdateStatus.upToDate);
      }
    } catch (_) {
      _set(UpdateStatus.failed);
    } finally {
      _busy = false;
    }
  }

  /// Downloads the newest build and opens the Android installer.
  Future<void> update() async {
    final release = _release;
    if (_busy || release == null) return;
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
        await _download(release.apkUrl, apk, release.apkSize, (value) {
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
