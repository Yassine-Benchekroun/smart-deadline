import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/catalog/admin/catalog_admin_data.dart';
import 'package:smart_deadline/catalog/admin/catalog_admin_screen.dart';

void main() {
  testWidgets('admin requires three names and backs out of the editor first', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(640, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = _CatalogData();
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CatalogAdminScreen(data: data, onClose: () => closed += 1),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'New category'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'English name'),
      'Home',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'French name'),
      'Maison',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a name.'), findsOneWidget);
    expect(data.saved, isEmpty);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Arabic name'),
      'المنزل',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(data.saved.single, {'en': 'Home', 'fr': 'Maison', 'ar': 'المنزل'});
    expect(find.text('Categories'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'New category'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Categories'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
    expect(closed, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(closed, 1);
  });
}

class _CatalogData implements CatalogAdminData {
  final saved = <Map<String, String>?>[];

  @override
  Future<List<ManagedCatalogItem>> items(
    ManagedCatalogKind kind, {
    Map<String, String> filters = const {},
    String? batchColumn,
    Iterable<String> batchIds = const [],
  }) async => [];

  @override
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
    saved.add(names);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
