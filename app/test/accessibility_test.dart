import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/admin/admin_data.dart';
import 'package:smart_deadline/admin/admin_screens.dart';
import 'package:smart_deadline/deadlines/deadline_dashboard.dart';
import 'package:smart_deadline/deadlines/deadline_models.dart';
import 'package:smart_deadline/deadlines/deadline_repository.dart';
import 'package:smart_deadline/l10n/app_localizations.dart';
import 'package:smart_deadline/theme/app_theme.dart';

// Android accessibility guidelines on the main screens, light and dark,
// in left-to-right and right-to-left locales.
void main() {
  for (final brightness in Brightness.values) {
    for (final locale in ['en', 'ar']) {
      testWidgets('dashboard meets guidelines ($locale, ${brightness.name})', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(
          _app(
            locale,
            brightness,
            DeadlineDashboard(
              repository: _Repository(),
              profile: const SizedBox(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _expectGuidelines(tester);
        handle.dispose();
      });

      testWidgets(
        'admin overview meets guidelines ($locale, ${brightness.name})',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(500, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final handle = tester.ensureSemantics();
          await tester.pumpWidget(
            _app(
              locale,
              brightness,
              AdminShell(
                data: _Admin(),
                accounts: const SizedBox(),
                section: AdminSection.overview,
                onSection: (_) {},
                ruleEditor: (_) => const SizedBox(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _expectGuidelines(tester);
          handle.dispose();
        },
      );
    }
  }

  for (final locale in ['en', 'fr', 'ar']) {
    testWidgets('large text does not overflow ($locale)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final home in <Widget>[
        DeadlineDashboard(repository: _Repository(), profile: const SizedBox()),
        AdminShell(
          data: _Admin(),
          accounts: const SizedBox(),
          section: AdminSection.overview,
          onSection: (_) {},
          ruleEditor: (_) => const SizedBox(),
        ),
      ]) {
        await tester.pumpWidget(_app(locale, Brightness.light, home));
        await tester.pumpAndSettle();
        expect(
          MediaQuery.textScalerOf(tester.element(find.byType(Scaffold).first))
              .scale(10),
          20,
        );
        expect(tester.takeException(), isNull);
      }
    });
  }
}

Future<void> _expectGuidelines(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(textContrastGuideline));
}

Widget _app(String locale, Brightness brightness, Widget home) => MaterialApp(
  locale: Locale(locale),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  theme: brightness == Brightness.dark
      ? SmartDeadlineTheme.dark()
      : SmartDeadlineTheme.light(),
  home: home,
);

class _Admin implements AdminData {
  @override
  Future<AdminOverview> overview() async => AdminOverview.fromJson(const {
    'users_total': 4,
    'users_active': 3,
    'deadlines_urgent': 1,
    'deadlines_expired': 1,
    'reminders_failed_7d': 1,
  });

  @override
  Future<List<ReminderProblem>> problems({DateTime? before}) async => [];

  @override
  Future<List<AuditEntry>> audit({AuditEntry? after}) async => [];
}

class _Repository implements DeadlineRepository {
  @override
  Future<DashboardSnapshot> loadDashboard({String? ownerId}) async =>
      DashboardSnapshot(
        today: DateTime.utc(2029, 12, 10),
        groups: [
          DashboardGroup(
            id: 'car',
            icon: 'car',
            names: const {'en': 'My car', 'ar': 'سيارتي'},
            deadlines: [
              for (final (id, end) in [
                ('due', DateTime.utc(2029, 12, 10)),
                ('late', DateTime.utc(2029, 12, 9)),
                ('valid', DateTime.utc(2030, 3, 1)),
              ])
                DashboardDeadline(
                  id: id,
                  typeId: id,
                  icon: null,
                  names: {'en': '$id document', 'ar': 'وثيقة $id'},
                  startDate: DateTime.utc(2029, 12, 1),
                  endDate: end,
                  dateRevision: 1,
                  writeVersion: 1,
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
