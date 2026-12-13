import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/catalog/catalog_repository.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';

void main() {
  test('dashboard groups read which category a copy belongs to', () {
    final group = DashboardGroup.fromJson({
      'id': 'clio',
      'template_id': 'vehicle',
      'icon': 'car',
      'custom_name': true,
      'names': {'en': 'Clio', 'fr': 'Clio', 'ar': 'Clio'},
      'category_names': {'en': 'Vehicle', 'fr': 'Véhicule', 'ar': 'المركبة'},
      'types': <Object>[],
    });
    expect(group.templateId, 'vehicle');
    expect(group.customName, isTrue);
    expect(group.nameFor('fr'), 'Clio');
    expect(group.categoryNameFor('fr'), 'Véhicule');

    // Older servers send neither field.
    final legacy = DashboardGroup.fromJson({
      'id': 'car',
      'icon': 'car',
      'names': {'en': 'Vehicle'},
      'types': <Object>[],
    });
    expect(legacy.templateId, isNull);
    expect(legacy.customName, isFalse);
    expect(copyCounts([group, legacy]), {'vehicle': 1});
  });

  test('server refusals map to clear problems', () {
    expect(
      categoryCopyProblem(
        Exception('This name is already used in this category'),
      ),
      CategoryCopyProblem.duplicateName,
    );
    expect(
      categoryCopyProblem(
        Exception('The last copy of a category cannot be removed'),
      ),
      CategoryCopyProblem.lastCopy,
    );
    expect(
      categoryCopyProblem(Exception('This category already has 20 copies')),
      CategoryCopyProblem.tooMany,
    );
    expect(
      categoryCopyProblem(StateError('offline')),
      CategoryCopyProblem.other,
    );
  });

  testWidgets('a user adds a second car with its own name', (tester) async {
    await tester.binding.setSurfaceSize(const Size(740, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final copies = _Copies();
    final repository = _Repository(copies);
    await tester.pumpWidget(_app(repository, copies));
    await tester.pumpAndSettle();

    // Only one car, shown open: no remove button.
    expect(find.byKey(const ValueKey('rename:car')), findsOneWidget);
    expect(find.byKey(const ValueKey('remove:car')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('add-copy')));
    await tester.pumpAndSettle();
    expect(find.text('Add another car, home…'), findsOneWidget);

    // A blank name is refused before reaching the server.
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a name.'), findsOneWidget);
    expect(copies.created, isEmpty);

    // The server refuses a duplicate name; the dialog stays open.
    copies.refuseNext = 'This name is already used in this category';
    await tester.enterText(find.byKey(const ValueKey('copy-name')), 'Clio');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('You already use this name in this category.'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('copy-name')),
      '  Clio   rouge ',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(copies.created, [('vehicle', 'Clio rouge')]);
    expect(find.text('Clio rouge was added.'), findsOneWidget);

    // The new copy appears with its own sections, labelled with its category.
    expect(find.text('Clio rouge'), findsOneWidget);
    expect(find.text('Vehicle'), findsNWidgets(2));
    await tester.tap(find.text('Clio rouge'));
    await tester.pumpAndSettle();
    expect(find.text('Insurance'), findsNWidgets(2));

    // With two cars, either can be removed after confirming.
    await tester.tap(find.byKey(const ValueKey('remove:clio-rouge')));
    await tester.pumpAndSettle();
    expect(find.text('Remove Clio rouge?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(copies.removed, ['clio-rouge']);
    expect(find.text('Clio rouge'), findsNothing);
  });

  testWidgets('a user renames their first car', (tester) async {
    await tester.binding.setSurfaceSize(const Size(740, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final copies = _Copies();
    await tester.pumpWidget(_app(_Repository(copies), copies));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rename:car')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('copy-name')),
      "Dad's car",
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(copies.renamed, [('car', "Dad's car")]);
    expect(find.text("Dad's car"), findsOneWidget);
  });

  testWidgets('an administrator viewing an account gets no copy buttons', (
    tester,
  ) async {
    final copies = _Copies();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: DeadlineDashboard(
          repository: _Repository(copies),
          ownerId: 'someone',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-copy')), findsNothing);
  });
}

Widget _app(DeadlineRepository repository, CategoryCopyEditor copies) =>
    MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: DeadlineDashboard(
          repository: repository,
          profile: const SizedBox(),
          copies: copies,
        ),
      ),
    );

/// A tiny in-memory server for one user's cars.
class _Copies implements CategoryCopyEditor {
  final names = <String, String>{'car': 'Vehicle'};
  final custom = <String>{};
  final created = <(String, String)>[];
  final renamed = <(String, String)>[];
  final removed = <String>[];
  String? refuseNext;

  void _maybeRefuse() {
    final message = refuseNext;
    refuseNext = null;
    if (message != null) throw Exception(message);
  }

  @override
  Future<void> create(String templateId, String name) async {
    _maybeRefuse();
    created.add((templateId, name));
    final id = name.toLowerCase().replaceAll(' ', '-');
    names[id] = name;
    custom.add(id);
  }

  @override
  Future<void> rename(String instanceId, String name) async {
    _maybeRefuse();
    renamed.add((instanceId, name));
    names[instanceId] = name;
    custom.add(instanceId);
  }

  @override
  Future<void> remove(String instanceId) async {
    _maybeRefuse();
    removed.add(instanceId);
    names.remove(instanceId);
  }
}

class _Repository implements DeadlineRepository {
  _Repository(this.copies);
  final _Copies copies;

  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async =>
      DashboardSnapshot(
        today: DateTime.utc(2029, 12, 10),
        groups: [
          for (final MapEntry(key: id, value: name) in copies.names.entries)
            DashboardGroup(
              id: id,
              templateId: 'vehicle',
              icon: 'car',
              customName: copies.custom.contains(id),
              names: {'en': name},
              categoryNames: const {'en': 'Vehicle'},
              deadlines: [
                DashboardDeadline(
                  id: '$id-insurance',
                  typeId: 'insurance',
                  icon: null,
                  names: const {'en': 'Insurance'},
                  startDate: null,
                  endDate: null,
                  dateRevision: 0,
                  writeVersion: 0,
                  notes: null,
                  amountMad: null,
                  leadDays: 3,
                ),
              ],
            ),
        ],
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
