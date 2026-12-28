import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Soft rounded icon medallion on a warm-linen surface, matching Warm Pocket.
class WarmIconBadge extends StatelessWidget {
  const WarmIconBadge({
    super.key,
    required this.icon,
    this.foreground,
    this.background,
    this.size = 40,
    this.iconSize = 20,
  });

  final IconData icon;
  final Color? foreground;
  final Color? background;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = DeadlineStatusPalette.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background ?? palette.iconMedallion,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: foreground ?? scheme.onSurface),
    );
  }
}

/// High-contrast semantic pill combining icon, color, and plain label.
class WarmStatusPill extends StatelessWidget {
  const WarmStatusPill({
    super.key,
    required this.tone,
    required this.icon,
    required this.label,
    this.trailing,
  });

  final StatusTone tone;
  final IconData icon;
  final String label;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final textStyle = tabularStyle(Theme.of(context).textTheme.labelMedium)
        .copyWith(color: tone.foreground, fontWeight: FontWeight.w600);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(SmartDeadlineTheme.pillRadius),
        border: Border.all(color: tone.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: tone.foreground),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              trailing == null ? label : '$label · $trailing',
              style: textStyle,
              softWrap: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// Clean section heading with generous top rhythm (no eyebrow kickers).
class WarmSectionHeader extends StatelessWidget {
  const WarmSectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.topPadding = 16,
  });

  final String title;
  final Widget? trailing;
  final double topPadding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(4, topPadding, 4, 10),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Calm, friendly empty or error state inside a warm card.
class WarmEmptyCard extends StatelessWidget {
  const WarmEmptyCard({
    super.key,
    required this.icon,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WarmIconBadge(
              icon: icon,
              size: 52,
              iconSize: 26,
              foreground: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}

/// Borderless warm-linen recessed shelf used inside cards (no nested cards).
class WarmInsetPanel extends StatelessWidget {
  const WarmInsetPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.background,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? background;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final palette = DeadlineStatusPalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: background ?? palette.insetSurface,
        borderRadius: BorderRadius.circular(SmartDeadlineTheme.insetRadius),
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: child,
    );
  }
}

/// Aligns the AppBar title with the centered content column on wide desktop.
class WarmAppBarTitle extends StatelessWidget {
  const WarmAppBarTitle(this.text, {super.key, this.maxWidth = 760});

  final String text;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final wide =
        MediaQuery.sizeOf(context).width >= SmartDeadlineTheme.railBreakpoint;
    if (!wide) return Text(text);
    return Align(
      alignment: AlignmentDirectional.center,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(text),
        ),
      ),
    );
  }
}
