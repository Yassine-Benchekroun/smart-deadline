import 'package:supabase_flutter/supabase_flutter.dart';

import 'task_models.dart';

/// Reads and saves the signed-in user's own tasks.
abstract interface class TaskStore {
  Future<List<UserTask>> load();

  /// Saves the tasks the user confirmed, all or none.
  Future<int> create(List<TaskDraft> tasks, {bool fromVoice = false});

  Future<void> setDone(String id, bool done);

  Future<void> delete(String id);
}

class SupabaseTaskStore implements TaskStore {
  const SupabaseTaskStore(this._client);

  final SupabaseClient _client;

  @override
  Future<List<UserTask>> load() async {
    final rows = await _client.schema('api').rpc<List<dynamic>>('my_tasks');
    return rows
        .map((row) => UserTask.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList(growable: false);
  }

  @override
  Future<int> create(List<TaskDraft> tasks, {bool fromVoice = false}) async {
    final saved = await _client
        .schema('api')
        .rpc<List<dynamic>>(
          'create_tasks',
          params: {
            'p_tasks': [for (final task in tasks) task.toJson()],
            'p_source': fromVoice ? 'voice' : 'manual',
          },
        );
    return saved.length;
  }

  @override
  Future<void> setDone(String id, bool done) => _client
      .schema('api')
      .rpc<void>('set_task_done', params: {'p_task_id': id, 'p_done': done});

  @override
  Future<void> delete(String id) =>
      _client.schema('api').rpc<void>('delete_task', params: {'p_task_id': id});
}
