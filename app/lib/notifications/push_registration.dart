import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'notification_models.dart';
import 'notification_repository.dart';

/// Device push capabilities. The server schedules every reminder; the app never
/// schedules local notifications, so cancellation stays authoritative.
abstract interface class PushPlatform {
  Future<PushPermission> permission();
  Future<PushPermission> requestPermission();
  Future<String?> token();
  Future<void> deleteToken();
  Stream<String> get tokenRefresh;
  Stream<PushOpen> get opened;
  Stream<PushAlert> get foreground;
  Future<PushOpen?> initialOpen();
}

abstract interface class InstallationApi {
  Future<void> register({
    required String installationId,
    required String proof,
    required String? token,
    required bool permissionGranted,
  });
  Future<void> unregister({
    required String installationId,
    required String proof,
  });
}

abstract interface class InstallationStore {
  Future<({String id, String proof})> read();
}

class RepositoryInstallationApi implements InstallationApi {
  const RepositoryInstallationApi(this._repository);

  final NotificationRepository _repository;

  @override
  Future<void> register({
    required String installationId,
    required String proof,
    required String? token,
    required bool permissionGranted,
  }) => _repository.registerInstallation(
    installationId: installationId,
    proof: proof,
    token: token,
    permissionGranted: permissionGranted,
  );

  @override
  Future<void> unregister({
    required String installationId,
    required String proof,
  }) => _repository.unregisterInstallation(
    installationId: installationId,
    proof: proof,
  );
}

/// A random installation ID and proof in platform secure storage. The server
/// keeps only the proof's digest, so another account cannot take the binding.
class SecureInstallationStore implements InstallationStore {
  SecureInstallationStore(Uri project)
    : _prefix =
          'smart-deadline:${base64Url.encode(utf8.encode(project.origin))}:installation';

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  final String _prefix;

  @override
  Future<({String id, String proof})> read() async {
    var id = await _storage.read(key: '$_prefix:id');
    var proof = await _storage.read(key: '$_prefix:proof');
    if (id == null || proof == null) {
      id = _uuid();
      proof = _secret();
      await _storage.write(key: '$_prefix:id', value: id);
      await _storage.write(key: '$_prefix:proof', value: proof);
    }
    return (id: id, proof: proof);
  }

  static String _secret() {
    final random = Random.secure();
    return base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
  }

  static String _uuid() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class PushRegistrar {
  PushRegistrar({
    required this.platform,
    required this.store,
    required this.api,
  });

  final PushPlatform platform;
  final InstallationStore store;
  final InstallationApi api;
  StreamSubscription<String>? _refresh;

  Stream<PushOpen> get opened => platform.opened;
  Stream<PushAlert> get foreground => platform.foreground;
  Future<PushOpen?> initialOpen() => platform.initialOpen();

  /// Registers or refreshes this installation for the signed-in account.
  /// [prompt] asks the system for permission; otherwise only reads it.
  Future<PushPermission> sync({bool prompt = false}) async {
    final permission = prompt
        ? await platform.requestPermission()
        : await platform.permission();
    final granted = permission == PushPermission.granted;
    final token = granted ? await platform.token() : null;
    final installation = await store.read();
    await api.register(
      installationId: installation.id,
      proof: installation.proof,
      token: token,
      permissionGranted: granted && token != null,
    );
    _refresh ??= platform.tokenRefresh.listen((token) {
      unawaited(
        api
            .register(
              installationId: installation.id,
              proof: installation.proof,
              token: token,
              permissionGranted: true,
            )
            .catchError((_) {}),
      );
    });
    return permission;
  }

  /// Removes the server binding and the device token before sign-out.
  Future<void> signOut() async {
    await _refresh?.cancel();
    _refresh = null;
    try {
      final installation = await store.read();
      await api
          .unregister(
            installationId: installation.id,
            proof: installation.proof,
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // Sign-out continues offline. Session revocation also stops dispatch.
    }
    try {
      await platform.deleteToken().timeout(const Duration(seconds: 5));
    } catch (_) {}
  }
}

class FirebaseConfig {
  const FirebaseConfig({
    required this.apiKey,
    required this.appId,
    required this.senderId,
    required this.projectId,
  });

  final String apiKey;
  final String appId;
  final String senderId;
  final String projectId;

  /// Client-safe Firebase identifiers passed with --dart-define.
  static FirebaseConfig? fromEnvironment() {
    const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
    const appId = String.fromEnvironment('FIREBASE_APP_ID');
    const senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
    const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
    if ([apiKey, appId, senderId, projectId].any((value) => value.isEmpty)) {
      return null;
    }
    return const FirebaseConfig(
      apiKey: apiKey,
      appId: appId,
      senderId: senderId,
      projectId: projectId,
    );
  }

  FirebaseOptions get options => FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    messagingSenderId: senderId,
    projectId: projectId,
  );
}

// FCM registration tokens remain the send target used by the worker's
// HTTP v1 requests. firebase_messaging 17 deprecates the token calls in favour
// of Firebase Installation IDs; migrate both sides together in a later change.
// ignore_for_file: deprecated_member_use
class FirebasePushPlatform implements PushPlatform {
  FirebasePushPlatform._();

  static Future<FirebasePushPlatform> initialize(FirebaseConfig config) async {
    await Firebase.initializeApp(options: config.options);
    await FirebaseMessaging.instance.setAutoInitEnabled(true);
    return FirebasePushPlatform._();
  }

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  static PushPermission _map(AuthorizationStatus status) => switch (status) {
    AuthorizationStatus.authorized ||
    AuthorizationStatus.provisional => PushPermission.granted,
    AuthorizationStatus.denied ||
    AuthorizationStatus.deniedPermanently => PushPermission.denied,
    AuthorizationStatus.notDetermined => PushPermission.notDetermined,
  };

  @override
  Future<PushPermission> permission() async =>
      _map((await _messaging.getNotificationSettings()).authorizationStatus);

  @override
  Future<PushPermission> requestPermission() async =>
      _map((await _messaging.requestPermission()).authorizationStatus);

  @override
  Future<String?> token() => _messaging.getToken();

  @override
  Future<void> deleteToken() => _messaging.deleteToken();

  @override
  Stream<String> get tokenRefresh => _messaging.onTokenRefresh;

  @override
  Stream<PushOpen> get opened => FirebaseMessaging.onMessageOpenedApp
      .map((message) => PushOpen.fromData(message.data))
      .where((open) => open != null)
      .cast<PushOpen>();

  @override
  Stream<PushAlert> get foreground => FirebaseMessaging.onMessage
      .where((message) => message.notification != null)
      .map(
        (message) => PushAlert(
          title: message.notification!.title ?? '',
          body: message.notification!.body ?? '',
          open: PushOpen.fromData(message.data),
        ),
      );

  @override
  Future<PushOpen?> initialOpen() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : PushOpen.fromData(message.data);
  }
}
