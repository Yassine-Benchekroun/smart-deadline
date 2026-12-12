import 'package:supabase_flutter/supabase_flutter.dart';

import 'notification_models.dart';

class NotificationRepository {
  const NotificationRepository(this._client);

  static const pageSize = 30;

  final SupabaseClient _client;

  Future<List<NotificationRecord>> loadPage({
    String? ownerId,
    DateTime? before,
  }) async {
    final rows = await _client
        .schema('api')
        .rpc<List<dynamic>>(
          'notification_history_page',
          params: {
            'p_owner_id': ?ownerId,
            'p_before': ?before?.toUtc().toIso8601String(),
            'p_limit': pageSize,
          },
        );
    return rows
        .map(
          (row) => NotificationRecord.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList(growable: false);
  }

  Future<void> registerInstallation({
    required String installationId,
    required String proof,
    required String? token,
    required bool permissionGranted,
  }) async {
    await _client
        .schema('api')
        .rpc(
          'register_installation',
          params: {
            'p_installation_id': installationId,
            'p_proof': proof,
            'p_fcm_token': token,
            'p_permission_granted': permissionGranted,
          },
        );
  }

  Future<void> unregisterInstallation({
    required String installationId,
    required String proof,
  }) async {
    await _client
        .schema('api')
        .rpc(
          'unregister_installation',
          params: {'p_installation_id': installationId, 'p_proof': proof},
        );
  }
}
