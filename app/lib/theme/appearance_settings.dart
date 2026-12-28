import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_theme.dart';
import 'warm_widgets.dart';

/// Persists the user's local appearance choices (theme mode + living sky).
class AppearanceController extends ChangeNotifier {
  AppearanceController({
    ThemeMode initialThemeMode = ThemeMode.system,
    bool initialLivingBackground = true,
    FlutterSecureStorage? storage,
  }) : _themeMode = initialThemeMode,
       _livingBackground = initialLivingBackground,
       _storage = storage ?? const FlutterSecureStorage();

  static const _themeKey = 'smart_deadline_theme_mode';
  static const _skyKey = 'smart_deadline_living_sky';

  final FlutterSecureStorage _storage;
  ThemeMode _themeMode;
  bool _livingBackground;

  ThemeMode get themeMode => _themeMode;
  bool get livingBackground => _livingBackground;

  Future<void> load() async {
    try {
      final savedTheme = await _storage.read(key: _themeKey);
      final savedSky = await _storage.read(key: _skyKey);
      final nextTheme = switch (savedTheme) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => _themeMode,
      };
      final nextSky = switch (savedSky) {
        'off' => false,
        'on' => true,
        _ => _livingBackground,
      };
      if (nextTheme != _themeMode || nextSky != _livingBackground) {
        _themeMode = nextTheme;
        _livingBackground = nextSky;
        notifyListeners();
      }
    } catch (_) {
      // Storage may be unavailable in unit/widget tests; keep defaults.
    }
  }

  void setThemeMode(ThemeMode mode) {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    unawaited(_safeWrite(_themeKey, value));
  }

  void setLivingBackground(bool enabled) {
    if (_livingBackground == enabled) return;
    _livingBackground = enabled;
    notifyListeners();
    unawaited(_safeWrite(_skyKey, enabled ? 'on' : 'off'));
  }

  Future<void> _safeWrite(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {}
  }
}

/// Exposes [AppearanceController] to Settings/Profile without changing routes.
class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

enum _AppearanceLabel {
  appearance('Appearance', 'Apparence', 'المظهر'),
  light('Light', 'Clair', 'فاتح'),
  dark('Dark', 'Sombre', 'داكن'),
  system('Auto', 'Auto', 'تلقائي'),
  livingSky('Falling snow', 'Neige en arrière-plan', 'تساقط الثلج'),
  livingSkyHint(
    'Gentle snowflakes falling in the background',
    'Flocons de neige animés en arrière-plan',
    'ندف ثلج هادئة تتساقط في الخلفية',
  );

  const _AppearanceLabel(this.en, this.fr, this.ar);
  final String en;
  final String fr;
  final String ar;

  String of(BuildContext context) =>
      switch (Localizations.localeOf(context).languageCode) {
        'fr' => fr,
        'ar' => ar,
        _ => en,
      };
}

/// Light / Dark / Auto selector and Living Sky toggle shown in Profile.
class AppearanceControls extends StatelessWidget {
  const AppearanceControls({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Text(
          _AppearanceLabel.appearance.of(context),
          style: theme.textTheme.labelMedium,
        ),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          key: const ValueKey('theme-mode-picker'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: ThemeMode.light,
              icon: const Icon(Icons.light_mode_outlined, size: 18),
              label: Text(_AppearanceLabel.light.of(context)),
            ),
            ButtonSegment(
              value: ThemeMode.dark,
              icon: const Icon(Icons.dark_mode_outlined, size: 18),
              label: Text(_AppearanceLabel.dark.of(context)),
            ),
            ButtonSegment(
              value: ThemeMode.system,
              icon: const Icon(Icons.brightness_auto_outlined, size: 18),
              label: Text(_AppearanceLabel.system.of(context)),
            ),
          ],
          selected: {controller.themeMode},
          onSelectionChanged: (selected) {
            if (selected.isNotEmpty) controller.setThemeMode(selected.first);
          },
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey('living-sky-toggle'),
          contentPadding: EdgeInsets.zero,
          secondary: WarmIconBadge(
            icon: Icons.ac_unit,
            size: 38,
            iconSize: 19,
            foreground: theme.colorScheme.primary,
            background: theme.colorScheme.primaryContainer,
          ),
          title: Text(_AppearanceLabel.livingSky.of(context)),
          subtitle: Text(
            _AppearanceLabel.livingSkyHint.of(context),
            style: theme.textTheme.bodySmall,
          ),
          value: controller.livingBackground,
          onChanged: controller.setLivingBackground,
        ),
        if (controller.livingBackground)
          const SizedBox(height: 2)
        else
          const SizedBox.shrink(),
      ],
    );
  }
}

/// Helper so screens use transparent Scaffolds only when the living sky is active.
Color? scaffoldCanvasColor(BuildContext context) {
  final active =
      context.dependOnInheritedWidgetOfExactType<LivingSkyActive>()?.isActive ??
      false;
  return active ? Colors.transparent : null;
}

/// Inherited marker telling descendant Scaffolds to stay transparent over the sky.
class LivingSkyActive extends InheritedWidget {
  const LivingSkyActive({
    super.key,
    required this.isActive,
    required super.child,
  });

  final bool isActive;

  @override
  bool updateShouldNotify(LivingSkyActive oldWidget) =>
      isActive != oldWidget.isActive;
}

/// Resolves theme brightness cleanly with [SmartDeadlineTheme].
Brightness effectiveBrightness(BuildContext context, ThemeMode mode) =>
    switch (mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };

/// Convenience accessor for tests or callers verifying theme token presence.
DeadlineStatusPalette appearancePalette(BuildContext context) =>
    DeadlineStatusPalette.of(context);
