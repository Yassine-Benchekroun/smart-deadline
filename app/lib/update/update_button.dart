import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'app_update.dart';

/// Places the round update button over every screen of the app.
class UpdateLayer extends StatefulWidget {
  const UpdateLayer({super.key, required this.updater, required this.child});

  final AppUpdater updater;
  final Widget child;

  @override
  State<UpdateLayer> createState() => _UpdateLayerState();
}

class _UpdateLayerState extends State<UpdateLayer> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.updater.check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.updater.resumed();
  }

  @override
  Widget build(BuildContext context) => UpdateScope(
    updater: widget.updater,
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        SafeArea(
          child: Align(
            // Bottom left in every language, above the navigation bar.
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 92),
              child: UpdateButton(updater: widget.updater),
            ),
          ),
        ),
      ],
    ),
  );
}

/// A circle that lights up when a newer version is published. When there is
/// nothing to install it stays visible but switched off and cannot be tapped.
class UpdateButton extends StatelessWidget {
  const UpdateButton({super.key, required this.updater});

  final AppUpdater updater;

  static const size = 48.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final text = context.l10n;
      final lit = updater.hasUpdate;
      final status = updater.status;
      final busy =
          status == UpdateStatus.downloading ||
          status == UpdateStatus.installing;

      final label = switch (status) {
        UpdateStatus.available => text.updateAvailable,
        UpdateStatus.downloading => text.updateDownloading(
          ((updater.progress ?? 0) * 100).round(),
        ),
        UpdateStatus.needsPermission => text.updateAllowInstall,
        UpdateStatus.installing => text.updateInstalling,
        UpdateStatus.failed when lit => text.updateFailed,
        _ => text.updateNone,
      };

      Future<void> onTap() async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        await updater.update();
        if (!context.mounted) return;
        final message = switch (updater.status) {
          UpdateStatus.needsPermission => text.updateAllowInstall,
          UpdateStatus.failed => text.updateFailed,
          _ => null,
        };
        if (message != null) {
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
        }
      }

      final enabled = lit && !busy;
      return Semantics(
        button: true,
        enabled: enabled,
        label: label,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Material(
                key: const ValueKey('update-button'),
                shape: CircleBorder(
                  side: BorderSide(
                    color: lit ? colors.primary : colors.outlineVariant,
                  ),
                ),
                color: lit
                    ? colors.primary
                    : colors.surfaceContainerHighest.withValues(alpha: 0.7),
                elevation: lit ? 6 : 0,
                shadowColor: lit ? colors.primary : null,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: enabled ? onTap : null,
                  child: SizedBox.square(
                    dimension: size,
                    child: Icon(
                      Icons.system_update,
                      size: 22,
                      color: lit
                          ? colors.onPrimary
                          : colors.onSurface.withValues(alpha: 0.38),
                    ),
                  ),
                ),
              ),
              if (busy)
                IgnorePointer(
                  child: SizedBox.square(
                    dimension: size,
                    child: CircularProgressIndicator(
                      value: status == UpdateStatus.downloading
                          ? updater.progress
                          : null,
                      strokeWidth: 3,
                      color: lit ? colors.tertiary : colors.outline,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
