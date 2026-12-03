import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_deadline/main.dart' as app;

void main() {
  testWidgets('launches the Smart Deadline shell', (tester) async {
    app.main();
    await tester.pumpAndSettle();

    expect(find.text('Smart Deadline'), findsOneWidget);
    expect(find.text('Development build'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses the system dark theme', (tester) async {
    final platform = tester.binding.platformDispatcher;
    platform.platformBrightnessTestValue = Brightness.dark;
    addTearDown(platform.clearPlatformBrightnessTestValue);

    app.main();
    await tester.pumpAndSettle();

    final title = tester.element(find.text('Smart Deadline'));
    expect(Theme.of(title).brightness, Brightness.dark);
  });
}
