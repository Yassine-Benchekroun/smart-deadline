import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'secure_session_store.dart';

enum AccountRole { user, admin }

enum AccountStatus { pending, active, deactivated, deleting }

enum AccountOperation { invite, deactivate, activate, delete, retry }

class AccountIdentity {
  const AccountIdentity({
    required this.userId,
    required this.role,
    required this.status,
    required this.language,
    required this.needsMfa,
    this.needsPassword = true,
  });

  factory AccountIdentity.fromJson(Map<String, dynamic> json) =>
      AccountIdentity(
        userId: json['user_id'] as String,
        role: AccountRole.values.byName(json['role'] as String),
        status: AccountStatus.values.byName(json['status'] as String),
        language: json['language'] as String?,
        needsMfa: json['needs_mfa'] as bool,
        needsPassword: json['needs_password'] as bool? ?? true,
      );

  final String userId;
  final AccountRole role;
  final AccountStatus status;
  final String? language;
  final bool needsMfa;
  final bool needsPassword;

  AccountIdentity withLanguage(String language) => AccountIdentity(
    userId: userId,
    role: role,
    status: status,
    language: language,
    needsMfa: needsMfa,
    needsPassword: needsPassword,
  );
}

class SessionRoute {
  const SessionRoute({this.identity, this.passwordRecovery = false});

  final AccountIdentity? identity;
  final bool passwordRecovery;
}

class AccountSummary {
  const AccountSummary({
    required this.id,
    required this.status,
    required this.role,
    this.name,
    this.email,
  });

  factory AccountSummary.fromJson(Map<String, dynamic> json) => AccountSummary(
    id: json['user_id'] as String,
    status: AccountStatus.values.byName(json['status'] as String),
    role: AccountRole.values.byName(json['role'] as String),
    name: json['display_name'] as String?,
    email: json['email'] as String?,
  );

  final String id;
  final String? name;
  final String? email;
  final AccountStatus status;
  final AccountRole role;
}

class LifecycleAction {
  const LifecycleAction({
    required this.id,
    required this.action,
    required this.state,
    this.userId,
  });

  factory LifecycleAction.fromJson(Map<String, dynamic> json) =>
      LifecycleAction(
        id: json['id'] as String,
        action: json['action'] as String,
        state: json['state'] as String,
        userId: json['target_user_id'] as String?,
      );

  final String id;
  final String action;
  final String state;
  final String? userId;

  bool get completed => state == 'completed';
}

class TotpSetup {
  const TotpSetup(this.id, this.secret);

  final String id;
  final String secret;
}

abstract interface class AuthRepository {
  Stream<void> get sessionChanges;
  Future<SessionRoute> readSession();
  Future<void> signIn(String email, String password);
  Future<void> acceptInvitation(String email, String code);
  Future<void> sendRecoveryCode(String email);
  Future<void> verifyRecoveryCode(String email, String code);
  Future<void> completeOnboarding(String? password, String language);
  Future<void> setLanguage(String language);
  Future<void> completeRecovery(String password);
  Future<void> sendPasswordChangeCode();
  Future<void> changePassword(String password, String code);
  Future<List<String>> verifiedFactors();
  Future<TotpSetup> enrollTotp();
  Future<void> verifyTotp(String factorId, String code);
  Future<void> signOut();
  Future<List<AccountSummary>> listAccounts(String search);
  Future<List<LifecycleAction>> unfinishedActions();
  Future<void> updateAccountName(String userId, String? name);
  Future<LifecycleAction> accountAction(
    AccountOperation action, {
    String? email,
    String? userId,
    String? requestId,
  });
}

class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this._client, this._storage, {this.beforeSignOut});

  final SupabaseClient _client;
  final SecureSessionStore _storage;

  /// Best-effort cleanup that still needs the current session, such as
  /// removing this device's push binding.
  final Future<void> Function()? beforeSignOut;
  final Map<String, String> _unconfirmedRequests = {};
  int _signOutGeneration = 0;
  GoTrueClient get _auth => _client.auth;

  @override
  Stream<void> get sessionChanges => _auth.onAuthStateChange
      .where((state) => state.event != AuthChangeEvent.userUpdated)
      .map<void>((_) {});

  @override
  Future<SessionRoute> readSession() async {
    if (_auth.currentSession?.isExpired ?? false) await _auth.refreshSession();
    final session = _auth.currentSession;
    if (session == null) return const SessionRoute();
    if (await _storage.needsRecovery(session.user.id)) {
      return const SessionRoute(passwordRecovery: true);
    }
    try {
      final response = await _client.schema('api').rpc('auth_state');
      if (_auth.currentUser?.id != session.user.id) {
        throw const FormatException('Session identity changed');
      }
      if (response == null) {
        if (_auth.currentSession?.accessToken == session.accessToken) {
          await signOut();
        }
        return const SessionRoute();
      }
      final identity = AccountIdentity.fromJson(
        Map<String, dynamic>.from(response as Map),
      );
      if (identity.userId != _auth.currentUser?.id) {
        throw const FormatException('Session identity changed');
      }
      return SessionRoute(identity: identity);
    } on PostgrestException catch (error) {
      if (error.code != '42501') rethrow;
      if (_auth.currentSession?.accessToken == session.accessToken) {
        await signOut();
      }
      return const SessionRoute();
    }
  }

  @override
  Future<void> signIn(String email, String password) async {
    await _storage.clearRecovery();
    await _auth.signInWithPassword(email: email.trim(), password: password);
  }

  @override
  Future<void> acceptInvitation(String email, String code) async {
    await _storage.clearRecovery();
    await _auth.verifyOTP(
      email: email.trim(),
      token: code.trim(),
      type: OtpType.invite,
    );
  }

  @override
  Future<void> sendRecoveryCode(String email) =>
      _auth.resetPasswordForEmail(email.trim());

  @override
  Future<void> verifyRecoveryCode(String email, String code) async {
    await _storage.markRecovery();
    // Keep the marker on any failure. Sign-in, invitation acceptance or logout
    // removes it so a recovery session cannot reopen onto a protected screen.
    final response = await _auth.verifyOTP(
      email: email.trim(),
      token: code.trim(),
      type: OtpType.recovery,
    );
    await _storage.markRecovery(response.session!.user.id);
  }

  @override
  Future<void> completeOnboarding(String? password, String language) async {
    if (password != null) {
      final invitedUser = _auth.currentUser;
      final email = invitedUser?.email;
      final signOutGeneration = _signOutGeneration;
      if (invitedUser == null || email == null) {
        throw const FormatException('The invitation session is unavailable');
      }
      try {
        await _auth.updateUser(UserAttributes(password: password));
      } on AuthException catch (error) {
        // A user can resume activation after the password was saved.
        if (error.code != 'same_password') rethrow;
      }
      if (_auth.currentUser?.id != invitedUser.id ||
          signOutGeneration != _signOutGeneration) {
        throw const FormatException('The invitation session changed');
      }
      final authenticated = await _auth.signInWithPassword(
        email: email,
        password: password,
      );
      if (signOutGeneration != _signOutGeneration) {
        if (authenticated.session?.accessToken ==
            _auth.currentSession?.accessToken) {
          await signOut();
        }
        throw const FormatException('The invitation session ended');
      }
      if (authenticated.user?.id != invitedUser.id) {
        throw const FormatException('The invitation identity changed');
      }
    }
    await _client
        .schema('api')
        .rpc('complete_onboarding', params: {'p_language': language});
  }

  @override
  Future<void> completeRecovery(String password) async {
    await _auth.updateUser(UserAttributes(password: password));
    // A restored recovery session stays restricted until a fresh sign-in.
    await signOut();
  }

  @override
  Future<void> setLanguage(String language) async {
    await _client
        .schema('api')
        .rpc('set_language', params: {'p_language': language});
  }

  @override
  Future<void> sendPasswordChangeCode() async {
    await _auth.reauthenticate();
  }

  @override
  Future<void> changePassword(String password, String code) async {
    await _auth.updateUser(
      UserAttributes(
        password: password,
        nonce: code.trim().isEmpty ? null : code.trim(),
      ),
    );
  }

  @override
  Future<List<String>> verifiedFactors() async {
    final factors = await _auth.mfa.listFactors();
    return factors.totp.map((factor) => factor.id).toList(growable: false);
  }

  @override
  Future<TotpSetup> enrollTotp() async {
    final factors = await _auth.mfa.listFactors();
    if (factors.totp.isNotEmpty) {
      throw const FormatException('An authenticator is already verified');
    }
    for (final factor in factors.all) {
      if (factor.factorType == FactorType.totp &&
          factor.status == FactorStatus.unverified) {
        await _auth.mfa.unenroll(factor.id);
      }
    }
    final result = await _auth.mfa.enroll(issuer: 'Smart Deadline');
    return TotpSetup(result.id, result.totp!.secret);
  }

  @override
  Future<void> verifyTotp(String factorId, String code) async {
    await _auth.mfa.challengeAndVerify(factorId: factorId, code: code.trim());
  }

  @override
  Future<void> signOut() async {
    _signOutGeneration++;
    _unconfirmedRequests.clear();
    try {
      if (_auth.currentSession != null) await beforeSignOut?.call();
    } catch (_) {}
    try {
      await _auth.signOut();
    } finally {
      await _storage.removePersistedSession();
      await _storage.clearRecovery();
    }
  }

  @override
  Future<List<AccountSummary>> listAccounts(String search) async {
    final text = search.trim();
    final response = await _client
        .schema('api')
        .rpc(
          'search_accounts',
          params: {'p_query': text.isEmpty ? null : text, 'p_limit': 50},
        );
    return (response as List)
        .map(
          (row) =>
              AccountSummary.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList(growable: false);
  }

  @override
  Future<List<LifecycleAction>> unfinishedActions() async {
    final rows = await _client
        .schema('api')
        .from('account_actions')
        .select('id,action,target_user_id,state')
        .neq('state', 'completed')
        .order('id')
        .limit(30);
    return rows.map(LifecycleAction.fromJson).toList(growable: false);
  }

  @override
  Future<void> updateAccountName(String userId, String? name) async {
    await _client
        .schema('api')
        .rpc(
          'update_account_name',
          params: {'p_user_id': userId, 'p_display_name': name},
        );
  }

  @override
  Future<LifecycleAction> accountAction(
    AccountOperation action, {
    String? email,
    String? userId,
    String? requestId,
  }) async {
    final key = '${_auth.currentUser?.id}:${action.name}:$email:$userId';
    final id = requestId ?? _unconfirmedRequests.putIfAbsent(key, _requestId);
    final response = await _client.functions.invoke(
      'account-admin',
      body: {
        'action': action.name,
        'request_id': id,
        if (email != null) 'email': email.trim(),
        'user_id': ?userId,
      },
    );
    final operation = LifecycleAction.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
    _unconfirmedRequests.remove(key);
    return operation;
  }
}

String _requestId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
