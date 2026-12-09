import 'package:supabase_flutter/supabase_flutter.dart';

class CatalogRepository {
  const CatalogRepository(this._client);

  final SupabaseClient _client;

  Future<List<CatalogInstance>> load() async {
    final rows = await _client
        .schema('api')
        .rpc<List<dynamic>>('catalog_snapshot');
    return rows
        .map((row) => CatalogInstance.fromJson(row as Map<String, dynamic>))
        .toList(growable: false);
  }
}

class CatalogInstance {
  const CatalogInstance({
    required this.id,
    required this.names,
    required this.icon,
    required this.types,
  });

  factory CatalogInstance.fromJson(Map<String, dynamic> json) =>
      CatalogInstance(
        id: json['id'] as String,
        names: Map<String, String>.from(json['names'] as Map),
        icon: json['icon'] as String?,
        types: (json['types'] as List<dynamic>)
            .map((type) => CatalogType.fromJson(type as Map<String, dynamic>))
            .toList(growable: false),
      );

  final String id;
  final Map<String, String> names;
  final String? icon;
  final List<CatalogType> types;
}

class CatalogType {
  const CatalogType({
    required this.deadlineId,
    required this.names,
    required this.icon,
  });

  factory CatalogType.fromJson(Map<String, dynamic> json) => CatalogType(
    deadlineId: json['deadline_id'] as String,
    names: Map<String, String>.from(json['names'] as Map),
    icon: json['icon'] as String?,
  );

  final String deadlineId;
  final Map<String, String> names;
  final String? icon;
}
