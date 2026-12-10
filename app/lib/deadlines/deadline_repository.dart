import 'package:supabase_flutter/supabase_flutter.dart';

import 'deadline_models.dart';

class DeadlineRepository {
  const DeadlineRepository(this._client);

  static const historyPageSize = 50;
  static final _uuid = RegExp(
    r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$',
    caseSensitive: false,
  );

  final SupabaseClient _client;

  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async {
    final json = await _client
        .schema('api')
        .rpc<Map<String, dynamic>>(
          'dashboard_snapshot',
          params: {'p_owner_id': ?ownerId},
        );
    return DashboardSnapshot.fromJson(json);
  }

  Future<DeadlineSave> setEndDate(
    DashboardDeadline item,
    DateTime endDate,
  ) async {
    final json = await _client
        .schema('api')
        .rpc<Map<String, dynamic>>(
          'set_deadline_end_date',
          params: {
            'p_deadline_id': item.id,
            'p_expected_revision': item.dateRevision,
            'p_end_date': deadlineIsoDate(endDate),
          },
        );
    return DeadlineSave.fromJson(json);
  }

  Future<void> updateDetails(
    DashboardDeadline item, {
    required String? notes,
    required String? amountMad,
  }) async {
    await _client
        .schema('api')
        .rpc(
          'update_deadline_details',
          params: {
            'p_deadline_id': item.id,
            'p_expected_version': item.writeVersion,
            'p_amount_mad': amountMad,
            'p_notes': notes,
          },
        );
  }

  Future<List<RenewalRecord>> loadHistory({
    String? ownerId,
    String? deadlineId,
    RenewalRecord? after,
  }) async {
    var query = _client
        .schema('api')
        .from('renewal_history')
        .select(
          'id,deadline_id,user_id,old_start_date,old_end_date,new_start_date,new_end_date,'
          'old_revision,new_revision,actor_id,accepted_at,amount_mad,notes',
        );
    if (ownerId != null) query = query.eq('user_id', ownerId);
    if (deadlineId != null) query = query.eq('deadline_id', deadlineId);
    if (after != null) {
      final id = after.id;
      if (!_uuid.hasMatch(id)) {
        throw const FormatException('Invalid renewal history cursor');
      }
      final time = after.acceptedAt.toUtc().toIso8601String();
      query = query.or(
        'accepted_at.lt.$time,and(accepted_at.eq.$time,id.gt.$id)',
      );
    }
    final rows = await query
        .order('accepted_at', ascending: false)
        .order('id', ascending: true)
        .limit(historyPageSize);
    return rows.map(RenewalRecord.fromJson).toList(growable: false);
  }
}
