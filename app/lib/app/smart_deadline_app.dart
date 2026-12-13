import 'package:flutter/material.dart';

import '../admin/admin_data.dart';
import '../auth/auth_gate.dart';
import '../auth/auth_repository.dart';
import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';
import '../sync/live_updates.dart';
import '../update/app_update.dart';
import '../update/update_button.dart';

class SmartDeadlineApp extends StatefulWidget {
  const SmartDeadlineApp({
    super.key,
    this.repository,
    this.startupFailed = false,
    this.catalogBuilder,
    this.dashboardBuilder,
    this.liveUpdates,
    this.adminData,
    this.ruleEditor,
    this.updater,
  });

  final AuthRepository? repository;
  final RefreshSource? liveUpdates;
  final AdminData? adminData;
  final WidgetBuilder? ruleEditor;

  /// Shows the round update button when set (Android builds only).
  final AppUpdater? updater;
  final bool startupFailed;
  final CatalogBuilder? catalogBuilder;
  final DashboardBuilder? dashboardBuilder;

  @override
  State<SmartDeadlineApp> createState() => _SmartDeadlineAppState();
}

class _SmartDeadlineAppState extends State<SmartDeadlineApp> {
  Locale? _locale;

  void _setLanguage(String? language) {
    final locale = appLanguageNames.containsKey(language)
        ? Locale(language!)
        : null;
    if (_locale != locale) setState(() => _locale = locale);
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xff245a4b);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => context.l10n.appTitle,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: _locale,
      builder: widget.updater == null
          ? null
          : (context, child) =>
                UpdateLayer(updater: widget.updater!, child: child!),
      theme: ThemeData(colorSchemeSeed: seed),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
      home: widget.repository == null
          ? _StartupScreen(
              startupFailed: widget.startupFailed,
              onLanguageChanged: _setLanguage,
            )
          : AuthGate(
              repository: widget.repository!,
              catalogBuilder: widget.catalogBuilder,
              dashboardBuilder: widget.dashboardBuilder,
              liveUpdates: widget.liveUpdates,
              adminData: widget.adminData,
              ruleEditor: widget.ruleEditor,
              onLanguageChanged: _setLanguage,
            ),
    );
  }
}

class _StartupScreen extends StatelessWidget {
  const _StartupScreen({
    required this.startupFailed,
    required this.onLanguageChanged,
  });

  final bool startupFailed;
  final ValueChanged<String> onLanguageChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = context.l10n;

    return Scaffold(
      appBar: AppBar(actions: [LanguageMenu(onSelected: onLanguageChanged)]),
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
                    text.appTitle,
                    style: theme.textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  startupFailed ? text.startupFailed : text.backendRequired,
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
