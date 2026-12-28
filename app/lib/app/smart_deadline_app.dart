import 'dart:async';

import 'package:flutter/material.dart';

import '../admin/admin_data.dart';
import '../auth/auth_gate.dart';
import '../auth/auth_repository.dart';
import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';
import '../sync/live_updates.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_settings.dart';
import '../theme/living_background.dart';
import '../theme/warm_widgets.dart';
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
  final _appearance = AppearanceController();
  Locale? _locale;

  @override
  void initState() {
    super.initState();
    unawaited(_appearance.load());
  }

  @override
  void dispose() {
    _appearance.dispose();
    super.dispose();
  }

  void _setLanguage(String? language) {
    final locale = appLanguageNames.containsKey(language)
        ? Locale(language!)
        : null;
    if (_locale != locale) setState(() => _locale = locale);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _appearance,
    builder: (context, _) => AppearanceScope(
      controller: _appearance,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (context) => context.l10n.appTitle,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: _locale,
        themeMode: _appearance.themeMode,
        builder: (context, child) {
          Widget content = child ?? const SizedBox.shrink();
          if (widget.updater != null) {
            content = UpdateLayer(updater: widget.updater!, child: content);
          }
          return LivingSkyBackdrop(
            enabled: _appearance.livingBackground,
            child: content,
          );
        },
        theme: SmartDeadlineTheme.light(),
        darkTheme: SmartDeadlineTheme.dark(),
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
      ),
    ),
  );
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
      backgroundColor: scaffoldCanvasColor(context),
      appBar: AppBar(actions: [LanguageMenu(onSelected: onLanguageChanged)]),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      WarmIconBadge(
                        icon: startupFailed
                            ? Icons.cloud_off_outlined
                            : Icons.event_available_outlined,
                        size: 56,
                        iconSize: 28,
                        foreground: theme.colorScheme.primary,
                        background: theme.colorScheme.primaryContainer,
                      ),
                      const SizedBox(height: 16),
                      Semantics(
                        header: true,
                        child: Text(
                          text.appTitle,
                          style: theme.textTheme.headlineSmall,
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        startupFailed
                            ? text.startupFailed
                            : text.backendRequired,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
