import 'package:flutter/material.dart';

import '../auth/auth_gate.dart';
import '../auth/auth_repository.dart';

class SmartDeadlineApp extends StatelessWidget {
  const SmartDeadlineApp({
    super.key,
    this.repository,
    this.startupFailed = false,
  });

  final AuthRepository? repository;
  final bool startupFailed;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xff245a4b);

    return MaterialApp(
      title: 'Smart Deadline',
      theme: ThemeData(colorSchemeSeed: seed),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
      home: repository == null
          ? _StartupScreen(startupFailed: startupFailed)
          : AuthGate(repository: repository!),
    );
  }
}

class _StartupScreen extends StatelessWidget {
  const _StartupScreen({required this.startupFailed});

  final bool startupFailed;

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
                Text(
                  startupFailed
                      ? 'Authentication could not initialize. Restart the app after unlocking your device.'
                      : 'Authentication requires a configured Supabase project.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
