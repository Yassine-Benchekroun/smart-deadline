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
  String get _accounts => '$_prefix:accounts';

  /// At most this many other accounts stay signed in on the device.
  static const maxSavedAccounts = 5;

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

  /// Other accounts that stay signed in on this device for quick switching.
  /// Each entry keeps only that account's refresh token, email and role
  /// (never a password) in the platform's encrypted storage, keyed by the
  /// account's user id.
  Future<Map<String, Map<String, dynamic>>> savedAccounts() async {
    final raw = await _storage.read(key: _accounts);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if (entry.value case final Map<String, dynamic> value
              when value['refresh_token'] is String)
            entry.key: value,
      };
    } catch (_) {
      await _storage.delete(key: _accounts);
      return {};
    }
  }

  Future<void> saveAccount(String userId, Map<String, dynamic> account) async {
    final accounts = await savedAccounts()
      ..remove(userId);
    final kept = accounts.entries.toList();
    while (kept.length >= maxSavedAccounts) {
      kept.removeAt(0);
    }
    await _writeAccounts({
      for (final entry in kept) entry.key: entry.value,
      userId: account,
    });
  }

  Future<void> forgetAccount(String userId) async {
    final accounts = await savedAccounts();
    if (accounts.remove(userId) != null) await _writeAccounts(accounts);
  }

  Future<void> _writeAccounts(Map<String, Map<String, dynamic>> accounts) =>
      accounts.isEmpty
      ? _storage.delete(key: _accounts)
      : _storage.write(key: _accounts, value: jsonEncode(accounts));
}
