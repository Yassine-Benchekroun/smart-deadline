import 'package:supabase_flutter/supabase_flutter.dart';

/// Lets a regular user keep several named copies of one category, such as
/// two cars. Each copy has its own sections and deadlines.
abstract interface class CategoryCopyEditor {
  /// Adds a copy of [templateId] called [name].
  Future<void> create(String templateId, String name);

  Future<void> rename(String instanceId, String name);

  /// Removes a copy; the server keeps the last copy of each category.
  Future<void> remove(String instanceId);
}

/// Why the server refused a copy change, for a clear message.
enum CategoryCopyProblem { duplicateName, lastCopy, tooMany, other }

CategoryCopyProblem categoryCopyProblem(Object error) {
  final text = error.toString();
  if (text.contains('already used')) return CategoryCopyProblem.duplicateName;
  if (text.contains('last copy')) return CategoryCopyProblem.lastCopy;
  if (text.contains('20 copies')) return CategoryCopyProblem.tooMany;
  return CategoryCopyProblem.other;
}

/// Longest name a copy can have; the server checks the same limit.
const categoryCopyNameLimit = 60;

class CatalogRepository implements CategoryCopyEditor {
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

  /// Hides or shows one of the user's categories on every phone they use.
  Future<void> setHidden(String instanceId, bool hidden) => _client
      .schema('api')
      .rpc<bool>(
        'set_category_hidden',
        params: {'p_instance_id': instanceId, 'p_hidden': hidden},
      );

  @override
  Future<void> create(String templateId, String name) => _client
      .schema('api')
      .rpc<String>(
        'create_category_instance',
        params: {'p_template_id': templateId, 'p_name': name},
      );

  @override
  Future<void> rename(String instanceId, String name) => _client
      .schema('api')
      .rpc<String>(
        'rename_category_instance',
        params: {'p_instance_id': instanceId, 'p_name': name},
      );

  @override
  Future<void> remove(String instanceId) => _client
      .schema('api')
      .rpc<bool>(
        'remove_category_instance',
        params: {'p_instance_id': instanceId},
      );
}

class CatalogInstance {
  const CatalogInstance({
    required this.id,
    required this.names,
    required this.icon,
    required this.types,
    this.hidden = false,
    this.customName = false,
    this.categoryNames = const {},
  });

  factory CatalogInstance.fromJson(Map<String, dynamic> json) =>
      CatalogInstance(
        id: json['id'] as String,
        hidden: json['hidden'] == true,
        customName: json['custom_name'] == true,
        categoryNames: json['category_names'] is Map
            ? Map<String, String>.from(json['category_names'] as Map)
            : const {},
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
  final bool hidden;

  /// True when this copy has its own name, such as "Clio".
  final bool customName;

  /// The names of the category this is a copy of.
  final Map<String, String> categoryNames;

  CatalogInstance withHidden(bool value) => CatalogInstance(
    id: id,
    names: names,
    icon: icon,
    types: types,
    hidden: value,
    customName: customName,
    categoryNames: categoryNames,
  );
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
