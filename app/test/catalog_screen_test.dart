import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/catalog/catalog_repository.dart';
import 'package:smart_deadline/catalog/catalog_screen.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';

void main() {
  testWidgets('shows independent cards and switches locale without reloading', (
    tester,
  ) async {
    final instances = [
      _instance('first-car', 'first-insurance', label: '1'),
      _instance('second-car', 'second-insurance', label: '2'),
    ];
    var loads = 0;
    Future<List<CatalogInstance>> load() async {
      loads++;
      return instances;
    }

    await tester.pumpWidget(_app('en', load));
    await tester.pumpAndSettle();
    expect(find.text('Car 1'), findsOneWidget);
    expect(find.text('Car 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('first-insurance')), findsOneWidget);
    expect(find.byKey(const ValueKey('second-insurance')), findsOneWidget);
    expect(find.text('Vehicle insurance'), findsNWidgets(2));

    await tester.pumpWidget(_app('fr', load));
    await tester.pumpAndSettle();
    expect(find.text('Voiture 1'), findsOneWidget);
    expect(find.text('Assurance automobile'), findsNWidgets(2));

    await tester.pumpWidget(_app('ar', load));
    await tester.pumpAndSettle();
    final arabicTitle = find.text('السيارة 1');
    expect(arabicTitle, findsOneWidget);
    expect(find.text('التأمين على السيارة'), findsNWidgets(2));
    expect(Directionality.of(tester.element(arabicTitle)), TextDirection.rtl);
    expect(find.byKey(const ValueKey('second-insurance')), findsOneWidget);
    expect(loads, 1);
  });

  testWidgets('localizes missing names and can retry a failed request', (
    tester,
  ) async {
    var attempts = 0;
    Future<List<CatalogInstance>> load() async {
      if (++attempts == 1) throw StateError('Database diagnostic');
      return [
        _instance(
          'first-car',
          'first-insurance',
          label: '1',
          includeArabicType: false,
        ),
      ];
    }

    await tester.pumpWidget(_app('ar', load));
    await tester.pumpAndSettle();
    final messages = AppLocalizations.of(tester.element(find.byType(AppBar)));
    expect(find.text(messages.catalogUnavailable), findsOneWidget);
    expect(find.text('Database diagnostic'), findsNothing);

    await tester.tap(find.text(messages.retry));
    await tester.pumpAndSettle();
    expect(find.text('السيارة 1'), findsOneWidget);
    expect(find.text(messages.catalogNameUnavailable), findsOneWidget);
    expect(find.text(messages.catalogUnavailable), findsNothing);
    expect(attempts, 2);
  });
}

Widget _app(String language, Future<List<CatalogInstance>> Function() load) =>
    MaterialApp(
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: RegularCatalogScreen(loadCatalog: load, onClose: () {}),
    );

CatalogInstance _instance(
  String id,
  String deadlineId, {
  required String label,
  bool includeArabicType = true,
}) => CatalogInstance.fromJson({
  'id': id,
  'icon': 'car',
  'names': {'en': 'Car $label', 'fr': 'Voiture $label', 'ar': 'السيارة $label'},
  'types': [
    {
      'id': 'insurance',
      'deadline_id': deadlineId,
      'icon': 'insurance',
      'names': {
        'en': 'Vehicle insurance',
        'fr': 'Assurance automobile',
        if (includeArabicType) 'ar': 'التأمين على السيارة',
      },
    },
  ],
});
