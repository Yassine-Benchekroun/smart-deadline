import 'package:supabase_flutter/supabase_flutter.dart';

enum ManagedCatalogKind {
  template('category_templates', 'template_translations', 'template_id'),
  type('deadline_types', 'type_translations', 'type_id'),
  instance('category_instances', 'instance_translations', 'instance_id');

  const ManagedCatalogKind(
    this.table,
    this.translationTable,
    this.translationId,
  );

  final String table;
  final String translationTable;
  final String translationId;
}

enum CatalogPublication { draft, published, archived }

class ManagedCatalogItem {
  const ManagedCatalogItem({
    required this.id,
    required this.kind,
    required this.names,
    required this.order,
    required this.publication,
    this.templateId,
    this.assignmentId,
    this.ownerId,
    this.icon,
    this.customName = false,
  });

  factory ManagedCatalogItem.read(
    ManagedCatalogKind kind,
    Map<String, dynamic> row,
    Map<String, String> names,
  ) => ManagedCatalogItem(
    id: row['id'] as String,
    kind: kind,
    names: names,
    order: row['sort_order'] as int,
    publication: kind == ManagedCatalogKind.instance
        ? ((row['active'] as bool)
              ? CatalogPublication.published
              : CatalogPublication.archived)
        : CatalogPublication.values.byName(row['status'] as String),
    templateId: row['template_id'] as String?,
    assignmentId: row['assignment_id'] as String?,
    ownerId: row['user_id'] as String?,
    icon: row['icon'] as String?,
    customName: row['custom_name'] as bool? ?? false,
  );

  final String id;
  final ManagedCatalogKind kind;
  final Map<String, String> names;
  final int order;
  final CatalogPublication publication;
  final String? templateId;
  final String? assignmentId;
  final String? ownerId;
  final String? icon;
  final bool customName;
}

class CatalogAssignment {
  const CatalogAssignment(this.id, this.ownerId, this.active, this.ownerName);

  final String id;
  final String ownerId;
  final bool active;
  final String? ownerName;
}

class CatalogAccount {
  const CatalogAccount(this.id, this.active, this.name, this.email);

  final String id;
  final bool active;
  final String? name;
  final String? email;

  String get label => name ?? email ?? id;
}

class CatalogRule {
  const CatalogRule({
    required this.leadDays,
    required this.localMinute,
    required this.daily,
    required this.overdueDays,
    required this.highPriority,
  });

  factory CatalogRule.read(Map<String, dynamic> row) => CatalogRule(
    leadDays: row['lead_days'] as int,
    localMinute: row['local_minute'] as int,
    daily: row['repeat_daily'] as bool,
    overdueDays: row['overdue_days'] as int,
    highPriority: row['priority'] == 'high',
  );

  final int leadDays;
  final int localMinute;
  final bool daily;
  final int overdueDays;
  final bool highPriority;
}

class CatalogAdminData {
  CatalogAdminData(this._client);

  final SupabaseClient _client;
  static const _pageSize = 100;

  Future<List<Map<String, dynamic>>> _rows(
    String table,
    String columns, {
    required String orderBy,
    Map<String, String> filters = const {},
    String? batchColumn,
    Iterable<String> batchIds = const [],
  }) async {
    final ids = batchIds.toList(growable: false);
    if (batchColumn != null && ids.isEmpty) return [];
    final rows = <Map<String, dynamic>>[];
    for (var batch = 0; batch == 0 || batch < ids.length; batch += _pageSize) {
      for (var offset = 0; ; offset += _pageSize) {
        var query = _client.schema('api').from(table).select(columns);
        for (final filter in filters.entries) {
          query = query.eq(filter.key, filter.value);
        }
        if (batchColumn != null) {
          query = query.inFilter(
            batchColumn,
            ids.skip(batch).take(_pageSize).toList(growable: false),
          );
        }
        final order = orderBy.split(',');
        var ordered = query.order(order.first, ascending: true);
        for (final column in order.skip(1)) {
          ordered = ordered.order(column, ascending: true);
        }
        final page = await ordered.range(offset, offset + _pageSize - 1);
        rows.addAll(page);
        if (page.length < _pageSize) break;
      }
    }
    return rows;
  }

  Future<List<ManagedCatalogItem>> items(
    ManagedCatalogKind kind, {
    Map<String, String> filters = const {},
    String? batchColumn,
    Iterable<String> batchIds = const [],
  }) async {
    final rows = await _rows(
      kind.table,
      switch (kind) {
        ManagedCatalogKind.template => 'id,status,icon,sort_order',
        ManagedCatalogKind.type => 'id,template_id,status,icon,sort_order',
        ManagedCatalogKind.instance =>
          'id,template_id,assignment_id,user_id,active,sort_order,custom_name',
      },
      orderBy: 'id',
      filters: filters,
      batchColumn: batchColumn,
      batchIds: batchIds,
    );
    final names = <String, Map<String, String>>{};
    for (final row in await _rows(
      kind.translationTable,
      '${kind.translationId},locale,name',
      orderBy: '${kind.translationId},locale',
      batchColumn: kind.translationId,
      batchIds: rows.map((row) => row['id'] as String),
    )) {
      (names[row[kind.translationId] as String] ??= {})[row['locale']
              as String] =
          row['name'] as String;
    }
    final items = rows.map((row) {
      final id = row['id'] as String;
      return ManagedCatalogItem.read(kind, row, names[id] ?? const {});
    }).toList();
    items.sort((left, right) {
      final order = left.order.compareTo(right.order);
      return order == 0 ? left.id.compareTo(right.id) : order;
    });
    return items;
  }

  Future<List<CatalogAssignment>> assignments(String templateId) async {
    final rows = await _rows(
      'category_assignments',
      'id,user_id,active',
      orderBy: 'id',
      filters: {'template_id': templateId},
    );
    final owners = await ownerNames(
      rows.map((row) => row['user_id'] as String),
    );
    return [
      for (final row in rows)
        CatalogAssignment(
          row['id'] as String,
          row['user_id'] as String,
          row['active'] as bool,
          owners[row['user_id']],
        ),
    ];
  }

  Future<Map<String, String>> ownerNames(Iterable<String> ownerIds) async => {
    for (final row in await _rows(
      'profiles',
      'user_id,display_name',
      orderBy: 'user_id',
      batchColumn: 'user_id',
      batchIds: ownerIds.toSet(),
    ))
      if (row['display_name'] case final String name)
        row['user_id'] as String: name,
  };

  Future<List<CatalogAccount>> searchAccounts(String query) async {
    final result =
        await _client
                .schema('api')
                .rpc(
                  'search_accounts',
                  params: {'p_query': query, 'p_limit': 50},
                )
            as List;
    return [
      for (final row in result.cast<Map<String, dynamic>>())
        CatalogAccount(
          row['user_id'] as String,
          row['status'] == 'active',
          row['display_name'] as String?,
          row['email'] as String?,
        ),
    ];
  }

  Future<void> saveItem({
    required ManagedCatalogKind kind,
    String? id,
    String? templateId,
    String? assignmentId,
    required CatalogPublication publication,
    required String? icon,
    required int order,
    required Map<String, String>? names,
  }) async {
    final params = <String, Object?>{
      'p_sort_order': order,
      'p_name_en': names?['en'],
      'p_name_fr': names?['fr'],
      'p_name_ar': names?['ar'],
    };
    final String rpc;
    switch (kind) {
      case ManagedCatalogKind.template:
        rpc = 'save_category_template';
        params.addAll({
          'p_template_id': id,
          'p_status': publication.name,
          'p_icon': icon,
        });
      case ManagedCatalogKind.type:
        rpc = 'save_deadline_type';
        params.addAll({
          'p_type_id': id,
          'p_template_id': templateId,
          'p_status': publication.name,
          'p_icon': icon,
        });
      case ManagedCatalogKind.instance:
        rpc = 'save_category_instance';
        params.addAll({
          'p_instance_id': id,
          'p_assignment_id': assignmentId,
          'p_active': publication == CatalogPublication.published,
          'p_custom_name': names != null,
        });
    }
    await _client.schema('api').rpc(rpc, params: params);
  }

  Future<List<String>> changeAssignments({
    required String templateId,
    required Iterable<String> ownerIds,
    required bool active,
    required bool preview,
    bool all = false,
  }) async {
    final result =
        await _client
                .schema('api')
                .rpc(
                  'set_category_assignments',
                  params: {
                    'p_template_id': templateId,
                    'p_user_ids': ownerIds.toList(growable: false),
                    'p_all': all,
                    'p_active': active,
                    'p_preview': preview,
                  },
                )
            as Map<String, dynamic>;
    return (result['owner_ids'] as List).cast<String>();
  }

  Future<List<ManagedCatalogItem>> moveSources(String typeId) async {
    final slots = await _rows(
      'deadlines',
      'id,instance_id',
      orderBy: 'id',
      filters: {'type_id': typeId},
    );
    return items(
      ManagedCatalogKind.instance,
      batchColumn: 'id',
      batchIds: slots.map((slot) => slot['instance_id'] as String),
    );
  }

  Future<int> moveType({
    required String typeId,
    required String templateId,
    required Map<String, String> instanceMap,
    required bool preview,
  }) async {
    final result =
        await _client
                .schema('api')
                .rpc(
                  'move_deadline_type',
                  params: {
                    'p_type_id': typeId,
                    'p_target_template_id': templateId,
                    'p_instance_map': instanceMap,
                    'p_preview': preview,
                  },
                )
            as Map<String, dynamic>;
    return result['affected_count'] as int;
  }

  Future<void> delete(ManagedCatalogItem item) async {
    await _client
        .schema('api')
        .rpc(
          'delete_catalog_item',
          params: {'p_kind': item.kind.name, 'p_id': item.id},
        );
  }

  Future<({CatalogRule? override, CatalogRule inherited})> rules(
    ManagedCatalogItem item,
  ) async {
    const columns =
        'scope,lead_days,local_minute,repeat_daily,overdue_days,priority';
    final results = await Future.wait([
      _rows(
        'notification_rules',
        columns,
        orderBy: 'scope',
        filters: {item.kind.translationId: item.id},
      ),
      _rows(
        'notification_rules',
        columns,
        orderBy: 'scope',
        filters: item.kind == ManagedCatalogKind.type
            ? {'template_id': item.templateId!}
            : {'scope': 'global'},
      ),
    ]);
    final inherited = results[1].isEmpty
        ? await _rows(
            'notification_rules',
            columns,
            orderBy: 'scope',
            filters: {'scope': 'global'},
          )
        : results[1];
    return (
      override: results[0].isEmpty ? null : CatalogRule.read(results[0].single),
      inherited: CatalogRule.read(inherited.single),
    );
  }

  Future<CatalogRule> globalRule() async {
    final rows = await _rows(
      'notification_rules',
      'scope,lead_days,local_minute,repeat_daily,overdue_days,priority',
      orderBy: 'scope',
      filters: {'scope': 'global'},
    );
    return CatalogRule.read(rows.single);
  }

  /// Saves an override for [item], or the global default when it is null.
  Future<void> saveRule(ManagedCatalogItem? item, CatalogRule rule) async {
    await _client
        .schema('api')
        .rpc(
          'save_notification_rule',
          params: {
            'p_scope': item?.kind.name ?? 'global',
            'p_scope_id': item?.id,
            'p_lead_days': rule.leadDays,
            'p_local_minute': rule.localMinute,
            'p_repeat_daily': rule.daily,
            'p_overdue_days': rule.overdueDays,
            'p_priority': rule.highPriority ? 'high' : 'normal',
          },
        );
  }

  Future<void> removeRule(ManagedCatalogItem item) async {
    await _client
        .schema('api')
        .rpc(
          'remove_notification_rule',
          params: {'p_scope': item.kind.name, 'p_scope_id': item.id},
        );
  }
}
