import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'appearance_settings.dart';

/// Continuously animated gentle falling snow backdrop over the Warm Pocket ground.
///
/// Renders behind transparent Scaffolds at 60fps via a lightweight [CustomPainter]
/// (zero video/GIF asset bloat), respects Android/OS Reduce Motion, and paints a
/// deterministic static frame inside widget tests so `pumpAndSettle()` completes.
class LivingSkyBackdrop extends StatefulWidget {
  const LivingSkyBackdrop({
    super.key,
    required this.enabled,
    required this.child,
    this.staticPhase,
  });

  final bool enabled;
  final Widget child;

  /// Optional fixed phase (0..1) used by deterministic visual captures.
  final double? staticPhase;

  @override
  State<LivingSkyBackdrop> createState() => _LivingSkyBackdropState();
}

class _LivingSkyBackdropState extends State<LivingSkyBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 28),
  );

  bool get _isRealAppBinding =>
      WidgetsBinding.instance.runtimeType == WidgetsFlutterBinding;

  void _syncTicker() {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final shouldRun =
        widget.enabled &&
        widget.staticPhase == null &&
        !reduceMotion &&
        _isRealAppBinding;
    if (shouldRun) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      if (_controller.isAnimating) _controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(LivingSkyBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return LivingSkyActive(isActive: false, child: widget.child);
    }
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return LivingSkyActive(
      isActive: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  painter: FallingSnowPainter(
                    phase: widget.staticPhase ?? _controller.value,
                    dark: dark,
                    ground: theme.scaffoldBackgroundColor,
                  ),
                  size: Size.infinite,
                ),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

/// Three-layer gentle falling pixel-snow painter over the plain Warm Pocket ground.
class FallingSnowPainter extends CustomPainter {
  const FallingSnowPainter({
    required this.phase,
    required this.dark,
    required this.ground,
  });

  final double phase;
  final bool dark;
  final Color ground;

  // Deterministic pseudo-random snowfield across 3 depth layers (far/mid/near).
  static const int _flakeCount = 58;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final bgPaint = Paint()..color = ground;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final flakePaint = Paint()..isAntiAlias = false;

    for (var i = 0; i < _flakeCount; i++) {
      // Deterministic hash values per flake so motion wraps seamlessly.
      final layer = i % 3; // 0 = far, 1 = mid, 2 = near
      final speed = switch (layer) {
        0 => 1.0,
        1 => 2.0,
        _ => 3.0,
      };
      final seedX = ((i * 73 + 19) % 100) / 100.0;
      final seedY = ((i * 41 + 7) % 100) / 100.0;
      final swayAmp = switch (layer) {
        0 => 8.0,
        1 => 14.0,
        _ => 20.0,
      };
      final swayCycles = (i % 2) + 1.0;

      final t = (seedY + phase * speed) % 1.0;
      final y = -12.0 + t * (size.height + 24.0);
      final x =
          (seedX * size.width +
              math.sin(t * math.pi * 2 * swayCycles + i * 0.9) * swayAmp) %
          size.width;

      // Soft fade at the very top and bottom edges.
      final edgeFade =
          (t < 0.06
                  ? t / 0.06
                  : t > 0.92
                  ? (1.0 - t) / 0.08
                  : 1.0)
              .clamp(0.0, 1.0);

      final px = switch (layer) {
        0 => 2.5,
        1 => 3.5,
        _ => 4.0,
      };
      final gx = (x / px).floorToDouble() * px;
      final gy = (y / px).floorToDouble() * px;

      if (dark) {
        final alpha =
            (switch (layer) {
              0 => 0.30,
              1 => 0.52,
              _ => 0.78,
            }) *
            edgeFade;
        final color =
            (i.isEven ? const Color(0xFFFFFFFF) : const Color(0xFFDBEAFE))
                .withValues(alpha: alpha);
        if (layer == 2 && i % 6 == 2) {
          _drawCrystal(canvas, flakePaint, gx, gy, px, color);
        } else {
          flakePaint.color = color;
          canvas.drawRect(Rect.fromLTWH(gx, gy, px, px), flakePaint);
        }
      } else {
        // On warm oat-stone light ground, pair cool-ice tint & crisp white core
        // so flakes stay softly visible without reducing text contrast.
        final iceAlpha =
            (switch (layer) {
              0 => 0.34,
              1 => 0.52,
              _ => 0.68,
            }) *
            edgeFade;
        final whiteAlpha =
            (switch (layer) {
              0 => 0.70,
              1 => 0.88,
              _ => 0.96,
            }) *
            edgeFade;
        final rim = const Color(0xFF94A8BF).withValues(alpha: iceAlpha);
        final core = const Color(0xFFFFFFFF).withValues(alpha: whiteAlpha);
        if (layer == 2 && i % 6 == 2) {
          _drawCrystal(canvas, flakePaint, gx, gy, px, rim);
          flakePaint.color = core;
          canvas.drawRect(Rect.fromLTWH(gx, gy, px, px), flakePaint);
        } else {
          flakePaint.color = rim;
          canvas.drawRect(Rect.fromLTWH(gx, gy + 1, px, px), flakePaint);
          flakePaint.color = core;
          canvas.drawRect(Rect.fromLTWH(gx, gy, px, px), flakePaint);
        }
      }
    }
  }

  void _drawCrystal(
    Canvas canvas,
    Paint paint,
    double gx,
    double gy,
    double px,
    Color color,
  ) {
    paint.color = color;
    canvas.drawRect(Rect.fromLTWH(gx, gy, px, px), paint);
    final arm = color.withValues(alpha: color.a * 0.65);
    paint.color = arm;
    canvas.drawRect(Rect.fromLTWH(gx - px, gy, px, px), paint);
    canvas.drawRect(Rect.fromLTWH(gx + px, gy, px, px), paint);
    canvas.drawRect(Rect.fromLTWH(gx, gy - px, px, px), paint);
    canvas.drawRect(Rect.fromLTWH(gx, gy + px, px, px), paint);
  }

  @override
  bool shouldRepaint(FallingSnowPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.dark != dark ||
      oldDelegate.ground != ground;
}
