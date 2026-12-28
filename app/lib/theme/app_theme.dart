import 'package:flutter/material.dart';

import '../deadlines/deadline_models.dart';

/// Semantic foreground, soft tint fill, and hairline border for a single state.
@immutable
class StatusTone {
  const StatusTone({
    required this.foreground,
    required this.background,
    required this.border,
  });

  final Color foreground;
  final Color background;
  final Color border;

  static StatusTone lerp(StatusTone a, StatusTone b, double t) => StatusTone(
    foreground: Color.lerp(a.foreground, b.foreground, t)!,
    background: Color.lerp(a.background, b.background, t)!,
    border: Color.lerp(a.border, b.border, t)!,
  );
}

/// High-contrast semantic status tokens for Warm Pocket in light and dark modes.
@immutable
class DeadlineStatusPalette extends ThemeExtension<DeadlineStatusPalette> {
  const DeadlineStatusPalette({
    required this.valid,
    required this.upcoming,
    required this.urgent,
    required this.expired,
    required this.unconfigured,
    required this.cardBorder,
    required this.insetSurface,
    required this.iconMedallion,
  });

  static const light = DeadlineStatusPalette(
    valid: StatusTone(
      foreground: Color(0xFF166534),
      background: Color(0xFFDCFCE7),
      border: Color(0xFFBBF7D0),
    ),
    upcoming: StatusTone(
      foreground: Color(0xFF9A3412),
      background: Color(0xFFFFEDD5),
      border: Color(0xFFFED7AA),
    ),
    urgent: StatusTone(
      foreground: Color(0xFFB91C1C),
      background: Color(0xFFFEE2E2),
      border: Color(0xFFFECACA),
    ),
    expired: StatusTone(
      foreground: Color(0xFF881337),
      background: Color(0xFFFFE4E6),
      border: Color(0xFFFECDD3),
    ),
    unconfigured: StatusTone(
      foreground: Color(0xFF57534E),
      background: Color(0xFFEFE8DC),
      border: Color(0xFFDFD6C7),
    ),
    cardBorder: Color(0xFFDFD6C7),
    insetSurface: Color(0xFFF6F1E9),
    iconMedallion: Color(0xFFEFE8DC),
  );

  static const dark = DeadlineStatusPalette(
    valid: StatusTone(
      foreground: Color(0xFF86EFAC),
      background: Color(0xFF133420),
      border: Color(0xFF1E5634),
    ),
    upcoming: StatusTone(
      foreground: Color(0xFFFDBA74),
      background: Color(0xFF3E210F),
      border: Color(0xFF6B3818),
    ),
    urgent: StatusTone(
      foreground: Color(0xFFFCA5A5),
      background: Color(0xFF431616),
      border: Color(0xFF7F1D1D),
    ),
    expired: StatusTone(
      foreground: Color(0xFFFDA4AF),
      background: Color(0xFF421423),
      border: Color(0xFF881337),
    ),
    unconfigured: StatusTone(
      foreground: Color(0xFFC7BFB4),
      background: Color(0xFF2F2A24),
      border: Color(0xFF4B4339),
    ),
    cardBorder: Color(0xFF463E35),
    insetSurface: Color(0xFF302B25),
    iconMedallion: Color(0xFF352F28),
  );

  final StatusTone valid;
  final StatusTone upcoming;
  final StatusTone urgent;
  final StatusTone expired;
  final StatusTone unconfigured;
  final Color cardBorder;
  final Color insetSurface;
  final Color iconMedallion;

  StatusTone forStatus(DeadlineStatus status) => switch (status) {
    DeadlineStatus.valid => valid,
    DeadlineStatus.upcoming => upcoming,
    DeadlineStatus.urgent => urgent,
    DeadlineStatus.expired => expired,
    DeadlineStatus.unconfigured => unconfigured,
  };

  static DeadlineStatusPalette of(BuildContext context) {
    final ext = Theme.of(context).extension<DeadlineStatusPalette>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  DeadlineStatusPalette copyWith({
    StatusTone? valid,
    StatusTone? upcoming,
    StatusTone? urgent,
    StatusTone? expired,
    StatusTone? unconfigured,
    Color? cardBorder,
    Color? insetSurface,
    Color? iconMedallion,
  }) => DeadlineStatusPalette(
    valid: valid ?? this.valid,
    upcoming: upcoming ?? this.upcoming,
    urgent: urgent ?? this.urgent,
    expired: expired ?? this.expired,
    unconfigured: unconfigured ?? this.unconfigured,
    cardBorder: cardBorder ?? this.cardBorder,
    insetSurface: insetSurface ?? this.insetSurface,
    iconMedallion: iconMedallion ?? this.iconMedallion,
  );

  @override
  DeadlineStatusPalette lerp(
    covariant ThemeExtension<DeadlineStatusPalette>? other,
    double t,
  ) {
    if (other is! DeadlineStatusPalette) return this;
    return DeadlineStatusPalette(
      valid: StatusTone.lerp(valid, other.valid, t),
      upcoming: StatusTone.lerp(upcoming, other.upcoming, t),
      urgent: StatusTone.lerp(urgent, other.urgent, t),
      expired: StatusTone.lerp(expired, other.expired, t),
      unconfigured: StatusTone.lerp(unconfigured, other.unconfigured, t),
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
      insetSurface: Color.lerp(insetSurface, other.insetSurface, t)!,
      iconMedallion: Color.lerp(iconMedallion, other.iconMedallion, t)!,
    );
  }
}

/// Tabular numeral helper so dates, day counts, and MAD amounts align cleanly.
TextStyle tabularStyle(TextStyle? base) => (base ?? const TextStyle()).copyWith(
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// Warm Pocket design system for Smart Deadline (Material 3, Android & Windows).
abstract final class SmartDeadlineTheme {
  static const double cardRadius = 20;
  static const double insetRadius = 14;
  static const double pillRadius = 999;

  /// Responsive breakpoint where bottom NavigationBar upgrades to NavigationRail.
  static const double railBreakpoint = 900;

  static ThemeData light() {
    const ground = Color(0xFFF5F0E8);
    const card = Color(0xFFFFFFFF);
    const inset = Color(0xFFEFE8DC);
    const insetHigh = Color(0xFFE6DDD0);
    const border = Color(0xFFDFD6C7);
    const borderStrong = Color(0xFF8C8275);
    const textPrimary = Color(0xFF231F1B);
    const textSecondary = Color(0xFF5E564D);
    const action = Color(0xFF1D4ED8);
    const actionSoft = Color(0xFFDBEAFE);
    const actionSoftInk = Color(0xFF1E3A8A);

    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: action,
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: actionSoft,
      onPrimaryContainer: actionSoftInk,
      secondary: Color(0xFF4E463E),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: inset,
      onSecondaryContainer: textPrimary,
      tertiary: Color(0xFF9A3412),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFFFEDD5),
      onTertiaryContainer: Color(0xFF7C2D12),
      error: Color(0xFFB91C1C),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFEE2E2),
      onErrorContainer: Color(0xFF7F1D1D),
      surface: ground,
      onSurface: textPrimary,
      onSurfaceVariant: textSecondary,
      surfaceContainerLowest: card,
      surfaceContainerLow: Color(0xFFFAF7F2),
      surfaceContainer: inset,
      surfaceContainerHigh: insetHigh,
      surfaceContainerHighest: Color(0xFFDDD3C4),
      outline: borderStrong,
      outlineVariant: border,
      shadow: Color(0x14231F1B),
      scrim: Color(0x66231F1B),
      inverseSurface: Color(0xFF231F1B),
      onInverseSurface: Color(0xFFF5F0E8),
      inversePrimary: Color(0xFF93C5FD),
    );

    return _buildTheme(
      scheme: scheme,
      palette: DeadlineStatusPalette.light,
      cardColor: const Color(0xEBFFFFFF),
      navSurface: card,
    );
  }

  static ThemeData dark() {
    const ground = Color(0xFF141210);
    const card = Color(0xFF25211C);
    const inset = Color(0xFF302B25);
    const insetHigh = Color(0xFF3A342D);
    const border = Color(0xFF463E35);
    const borderStrong = Color(0xFF867B6E);
    const textPrimary = Color(0xFFF5F0E8);
    const textSecondary = Color(0xFFC7BEB1);
    const action = Color(0xFF60A5FA);
    const actionInk = Color(0xFF0D1B36);
    const actionSoft = Color(0xFF1C3459);
    const actionSoftInk = Color(0xFFDBEAFE);

    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: action,
      onPrimary: actionInk,
      primaryContainer: actionSoft,
      onPrimaryContainer: actionSoftInk,
      secondary: Color(0xFFC9BFAF),
      onSecondary: Color(0xFF1D1915),
      secondaryContainer: Color(0xFF2E2822),
      onSecondaryContainer: textPrimary,
      tertiary: Color(0xFFFDBA74),
      onTertiary: Color(0xFF3E210F),
      tertiaryContainer: Color(0xFF472712),
      onTertiaryContainer: Color(0xFFFFEDD5),
      error: Color(0xFFFCA5A5),
      onError: Color(0xFF450A0A),
      errorContainer: Color(0xFF4C1619),
      onErrorContainer: Color(0xFFFFE4E6),
      surface: ground,
      onSurface: textPrimary,
      onSurfaceVariant: textSecondary,
      surfaceContainerLowest: Color(0xFF110F0D),
      surfaceContainerLow: card,
      surfaceContainer: inset,
      surfaceContainerHigh: insetHigh,
      surfaceContainerHighest: Color(0xFF403931),
      outline: borderStrong,
      outlineVariant: border,
      shadow: Color(0x66000000),
      scrim: Color(0x99000000),
      inverseSurface: Color(0xFFF5F0E8),
      onInverseSurface: Color(0xFF231F1B),
      inversePrimary: Color(0xFF1D4ED8),
    );

    return _buildTheme(
      scheme: scheme,
      palette: DeadlineStatusPalette.dark,
      cardColor: const Color(0xE025211C),
      navSurface: card,
    );
  }

  static ThemeData _buildTheme({
    required ColorScheme scheme,
    required DeadlineStatusPalette palette,
    required Color cardColor,
    required Color navSurface,
  }) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      extensions: [palette],
    );

    final textTheme = base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: scheme.onSurface,
      ),
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: scheme.onSurface,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontSize: 23,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: scheme.onSurface,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: scheme.onSurface,
      ),
      titleSmall: base.textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(
        color: scheme.onSurface,
        height: 1.4,
      ),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        color: scheme.onSurface,
        height: 1.4,
      ),
      bodySmall: base.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        height: 1.35,
      ),
      labelLarge: base.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      labelMedium: base.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: scheme.onSurfaceVariant,
      ),
    );

    final pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(pillRadius),
    );

    return base.copyWith(
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: BorderSide(color: palette.cardBorder),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        iconColor: scheme.onSurfaceVariant,
        collapsedIconColor: scheme.onSurfaceVariant,
      ),
      dividerTheme: DividerThemeData(
        color: palette.cardBorder,
        thickness: 1,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: pillShape,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: pillShape,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: BorderSide(color: scheme.outline),
          foregroundColor: scheme.onSurface,
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: pillShape,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          foregroundColor: scheme.primary,
          textStyle: textTheme.labelLarge,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        focusElevation: 1,
        hoverElevation: 1,
        highlightElevation: 2,
        shape: const StadiumBorder(),
        extendedTextStyle: textTheme.labelLarge,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.insetSurface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(insetRadius),
          borderSide: BorderSide(color: palette.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(insetRadius),
          borderSide: BorderSide(color: palette.cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(insetRadius),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(insetRadius),
          borderSide: BorderSide(color: scheme.error, width: 1.5),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(insetRadius),
          borderSide: BorderSide(color: scheme.error, width: 2),
        ),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: palette.insetSurface,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: palette.cardBorder),
        shape: pillShape,
        labelStyle: textTheme.labelMedium?.copyWith(color: scheme.onSurface),
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(
          color: scheme.onPrimaryContainer,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 80,
        indicatorColor: scheme.primaryContainer,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return textTheme.labelSmall?.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: navSurface,
        indicatorColor: scheme.primaryContainer,
        selectedIconTheme: IconThemeData(color: scheme.primary),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: textTheme.labelMedium?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: palette.cardBorder),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardColor,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(insetRadius),
        ),
        iconColor: scheme.onSurfaceVariant,
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}
