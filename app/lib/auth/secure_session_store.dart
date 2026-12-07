import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SecureSessionStore extends LocalStorage implements GotrueAsyncStorage {
  SecureSessionStore(Uri project)
    : _prefix =
          'smart-deadline:${base64Url.encode(utf8.encode(project.origin))}';

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  final String _prefix;

  String get _session => '$_prefix:session';
  String get _recovery => '$_prefix:recovery';

  @override
  Future<void> initialize() async {
    await _storage.containsKey(key: _session);
  }

  @override
  Future<bool> hasAccessToken() => _storage.containsKey(key: _session);

  @override
  Future<String?> accessToken() => _storage.read(key: _session);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _session);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _session, value: persistSessionString);

  @override
  Future<String?> getItem({required String key}) =>
      _storage.read(key: '$_prefix:pkce:$key');

  @override
  Future<void> setItem({required String key, required String value}) =>
      _storage.write(key: '$_prefix:pkce:$key', value: value);

  @override
  Future<void> removeItem({required String key}) =>
      _storage.delete(key: '$_prefix:pkce:$key');

  Future<bool> needsRecovery(String userId) async {
    final value = await _storage.read(key: _recovery);
    return value == 'verifying' || value == userId;
  }

  Future<void> markRecovery([String userId = 'verifying']) =>
      _storage.write(key: _recovery, value: userId);

  Future<void> clearRecovery() => _storage.delete(key: _recovery);
}
