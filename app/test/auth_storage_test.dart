import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/auth/backend_config.dart';
import 'package:smart_deadline/auth/secure_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('client accepts HTTPS with a publishable key only', () {
    const url = 'https://example.supabase.co';
    const key = 'sb_publishable_example';
    expect(BackendConfig.parse(url, key)?.url.origin, url);
    expect(BackendConfig.parse('http://example.supabase.co', key), isNull);
    expect(BackendConfig.parse(url, 'sb_secret_example'), isNull);
    expect(
      BackendConfig.parse('https://user@example.supabase.co', key),
      isNull,
    );
  });

  test(
    'session, PKCE, and recovery keys remain scoped to their project',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final project = Uri.parse('https://one.example');
      final first = SecureSessionStore(project);
      final restored = SecureSessionStore(project);
      final other = SecureSessionStore(Uri.parse('https://two.example'));
      await first.initialize();
      await first.persistSession('fixture-session');
      await first.setItem(key: 'fixture', value: 'fixture-verifier');
      await first.markRecovery('fixture-user');

      expect(await restored.accessToken(), 'fixture-session');
      expect(await restored.getItem(key: 'fixture'), 'fixture-verifier');
      expect(await restored.needsRecovery('fixture-user'), isTrue);
      expect(await restored.needsRecovery('other-user'), isFalse);
      expect(await other.hasAccessToken(), isFalse);
      expect(await other.getItem(key: 'fixture'), isNull);
      expect(await other.needsRecovery('fixture-user'), isFalse);

      await first.removePersistedSession();
      await first.removeItem(key: 'fixture');
      await first.clearRecovery();
      expect(await restored.hasAccessToken(), isFalse);
      expect(await restored.getItem(key: 'fixture'), isNull);
      expect(await restored.needsRecovery('fixture-user'), isFalse);
    },
  );

  test('saved accounts stay per project, capped and removable', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = SecureSessionStore(Uri.parse('https://one.example'));
    final other = SecureSessionStore(Uri.parse('https://two.example'));
    for (var i = 0; i < SecureSessionStore.maxSavedAccounts + 1; i++) {
      await store.saveAccount('user-$i', {
        'email': 'user$i@example.test',
        'role': 'user',
        'refresh_token': 'token-$i',
      });
    }
    final saved = await store.savedAccounts();
    expect(saved.length, SecureSessionStore.maxSavedAccounts);
    expect(saved.containsKey('user-0'), isFalse);
    expect(saved['user-5']?['refresh_token'], 'token-5');
    expect(saved.values.any((a) => a.containsKey('password')), isFalse);
    expect(await other.savedAccounts(), isEmpty);

    await store.forgetAccount('user-5');
    expect((await store.savedAccounts()).containsKey('user-5'), isFalse);
  });
}
