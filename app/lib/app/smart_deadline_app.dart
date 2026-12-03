import 'package:flutter/material.dart';

class SmartDeadlineApp extends StatelessWidget {
  const SmartDeadlineApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xff245a4b);

    return MaterialApp(
      title: 'Smart Deadline',
      theme: ThemeData(colorSchemeSeed: seed),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
      home: const _StartupScreen(),
    );
  }
}

class _StartupScreen extends StatelessWidget {
  const _StartupScreen();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Smart Deadline',
                    style: theme.textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Development build', textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
