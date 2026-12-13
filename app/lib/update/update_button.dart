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
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      SafeArea(
        child: Align(
          alignment: AlignmentDirectional.bottomEnd,
          child: Padding(
            // Stays above the bottom navigation bar.
            padding: const EdgeInsetsDirectional.only(end: 12, bottom: 92),
            child: UpdateButton(updater: widget.updater),
          ),
        ),
      ),
    ],
  );
}

/// A circle that lights up when a newer version is published.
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
          status == UpdateStatus.installing ||
          status == UpdateStatus.checking;

      final label = switch (status) {
        UpdateStatus.available => text.updateAvailable,
        UpdateStatus.downloading => text.updateDownloading(
          ((updater.progress ?? 0) * 100).round(),
        ),
        UpdateStatus.needsPermission => text.updateAllowInstall,
        UpdateStatus.installing => text.updateInstalling,
        UpdateStatus.failed => text.updateFailed,
        UpdateStatus.checking => text.updateChecking,
        UpdateStatus.upToDate => text.updateUpToDate,
      };

      Future<void> onTap() async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (lit) {
          await updater.update();
        } else {
          await updater.check(force: true);
        }
        if (!context.mounted) return;
        final message = switch (updater.status) {
          UpdateStatus.upToDate => text.updateUpToDate,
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

      return Semantics(
        button: true,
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
                color: lit ? colors.primary : colors.surfaceContainerHighest,
                elevation: lit ? 6 : 1,
                shadowColor: lit ? colors.primary : null,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: busy ? null : onTap,
                  child: SizedBox.square(
                    dimension: size,
                    child: Icon(
                      lit ? Icons.system_update : Icons.check,
                      size: 22,
                      color: lit ? colors.onPrimary : colors.outline,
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
