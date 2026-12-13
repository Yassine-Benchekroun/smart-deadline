import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/catalog/catalog_repository.dart';
import 'package:smart_deadline/catalog/catalog_screen.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';
import 'package:smart_deadline/whats_new/whats_new.dart';

void main() {
  group('hidden categories', () {
    testWidgets('home leaves hidden categories out and says how many', (
      tester,
    ) async {
      await tester.pumpWidget(_dashboard(_Repository()));
      await tester.pumpAndSettle();
      expect(find.text('My car'), findsOneWidget);
      expect(find.text('University'), findsNothing);
      expect(find.text('Total 1'), findsOneWidget);
      expect(
        find.text(
          'Hidden categories: 1. Show them again in Profile, then Categories.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('an administrator looking at an account sees everything', (
      tester,
    ) async {
      await tester.pumpWidget(
        _dashboard(_Repository(), ownerId: 'someone', whatsNew: null),
      );
      await tester.pumpAndSettle();
      expect(find.text('University'), findsOneWidget);
      expect(find.textContaining('Hidden categories'), findsNothing);
      expect(find.byKey(const ValueKey('whats-new')), findsNothing);
    });

    testWidgets('settings switch saves the choice and reverts on failure', (
      tester,
    ) async {
      final saved = <(String, bool)>[];
      var fail = false;
      await tester.pumpWidget(
        _catalog(
          () async => [
            _instance('car', 'Car', false),
            _instance('uni', 'Uni', true),
          ],
          (id, hidden) async {
            if (fail) throw StateError('offline');
            saved.add((id, hidden));
          },
        ),
      );
      await tester.pumpAndSettle();
      SwitchListTile tile(String id) =>
          tester.widget(find.byKey(ValueKey('show:$id')));
      expect(tile('car').value, isTrue);
      expect(tile('uni').value, isFalse);

      await tester.tap(find.byKey(const ValueKey('show:car')));
      await tester.pumpAndSettle();
      expect(saved, [('car', true)]);
      expect(tile('car').value, isFalse);

      fail = true;
      await tester.tap(find.byKey(const ValueKey('show:uni')));
      await tester.pumpAndSettle();
      expect(tile('uni').value, isFalse);
      expect(
        find.text("Couldn't save. Check your connection and try again."),
        findsOneWidget,
      );
    });
  });

  group("what's new", () {
    testWidgets('bell shows a count, opening clears it, hidden can be shown', (
      tester,
    ) async {
      final news = _News();
      final repository = _Repository();
      await tester.pumpWidget(_dashboard(repository, whatsNew: news));
      await tester.pumpAndSettle();
      final bell = find.byKey(const ValueKey('whats-new'));
      expect(bell, findsOneWidget);
      expect(
        find.descendant(of: bell, matching: find.text('3')),
        findsOneWidget,
      );

      await tester.tap(bell);
      await tester.pumpAndSettle();
      expect(news.seen, 1);
      expect(find.text('Hide categories'), findsOneWidget);
      expect(find.text('New category'), findsOneWidget);
      expect(find.text('New in My car'), findsOneWidget);
      expect(find.text('You hid this category.'), findsOneWidget);

      await tester.tap(find.text('Show it'));
      await tester.pumpAndSettle();
      expect(news.shown, ['uni']);
      expect(find.text("It's shown again."), findsOneWidget);

      // Closing the sheet: the badge is gone after the reload.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.descendant(of: bell, matching: find.text('3')), findsNothing);
    });

    test('reads server rows and skips unknown kinds', () {
      final item = WhatsNewItem.fromJson({
        'kind': 'section',
        'id': 'd1',
        'instance_id': 'i1',
        'hidden': true,
        'names': {'en': 'Rent'},
        'category_names': {'en': 'Home'},
      })!;
      expect(item.kind, WhatsNewKind.section);
      expect(item.hidden, isTrue);
      expect(item.categoryNames['en'], 'Home');
      expect(WhatsNewItem.fromJson({'kind': 'other', 'id': 'x'}), isNull);
    });
  });
}

Widget _wrap(Widget home) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: home,
);

Widget _dashboard(
  DeadlineRepository repository, {
  String? ownerId,
  WhatsNewSource? whatsNew,
}) => _wrap(
  DeadlineDashboard(
    repository: repository,
    profile: const SizedBox(),
    ownerId: ownerId,
    whatsNew: whatsNew,
  ),
);

Widget _catalog(
  Future<List<CatalogInstance>> Function() load,
  Future<void> Function(String, bool) setHidden,
) => _wrap(
  RegularCatalogScreen(loadCatalog: load, setHidden: setHidden, onClose: () {}),
);

CatalogInstance _instance(String id, String name, bool hidden) =>
    CatalogInstance.fromJson({
      'id': id,
      'icon': 'car',
      'hidden': hidden,
      'names': {'en': name, 'fr': name, 'ar': name},
      'types': const [],
    });

class _News implements WhatsNewSource {
  int seen = 0;
  final shown = <String>[];

  @override
  Future<List<WhatsNewItem>> load() async => seen > 0
      ? const []
      : const [
          WhatsNewItem(
            kind: WhatsNewKind.feature,
            id: 'f',
            title: {'en': 'Hide categories'},
            body: {'en': 'Open Profile'},
          ),
          WhatsNewItem(
            kind: WhatsNewKind.category,
            id: 'uni',
            instanceId: 'uni',
            hidden: true,
            names: {'en': 'University'},
          ),
          WhatsNewItem(
            kind: WhatsNewKind.section,
            id: 'd',
            instanceId: 'car',
            names: {'en': 'Parking'},
            categoryNames: {'en': 'My car'},
          ),
        ];

  @override
  Future<void> markSeen() async => seen++;

  @override
  Future<void> showCategory(String instanceId) async => shown.add(instanceId);
}

class _Repository implements DeadlineRepository {
  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async =>
      DashboardSnapshot.fromJson({
        'today': '2029-12-10',
        'groups': [
          {
            'id': 'car',
            'icon': 'car',
            'names': {'en': 'My car'},
            'types': [
              {
                'id': 't',
                'deadline_id': 'd',
                'icon': null,
                'names': {'en': 'Insurance'},
                'start_date': null,
                'end_date': null,
                'date_revision': 0,
                'write_version': 0,
                'notes': null,
                'amount_mad': null,
                'lead_days': 7,
              },
            ],
          },
          {
            'id': 'uni',
            'icon': 'school',
            'hidden': true,
            'names': {'en': 'University'},
            'types': const [],
          },
        ],
      });

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
