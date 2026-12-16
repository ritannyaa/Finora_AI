import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;

/// Motion design tokens.
///
/// Consistent animation feel across the entire app:
/// - Same durations for similar actions
/// - Same curves for similar feelings (playful, luxurious, snappy)
///
/// Use like:
///   AnimationController(duration: AppMotion.base, ...)
///   Tween(...).animate(CurvedAnimation(parent: c, curve: AppMotion.smooth))
class AppMotion {
  AppMotion._();

  // ==================== DURATIONS ====================

  /// 100ms — micro-feedback (tap ripple, hover).
  static const Duration instant = Duration(milliseconds: 100);

  /// 150ms — fast state changes (chip select, toggle).
  static const Duration fast = Duration(milliseconds: 150);

  /// 250ms — default UI transitions (screen enter, drawer, snackbar).
  static const Duration base = Duration(milliseconds: 250);

  /// 400ms — considered transitions (route change, expand card).
  static const Duration slow = Duration(milliseconds: 400);

  /// 700ms — dramatic entries (hero score reveal, first-time onboarding).
  static const Duration dramatic = Duration(milliseconds: 700);

  /// 1400ms — long animations (score ring fill, progress bar).
  static const Duration extended = Duration(milliseconds: 1400);

  // ==================== CURVES ====================

  /// Standard — most UI feels natural with this. Slight deceleration.
  static const Curve smooth = Curves.easeOutCubic;

  /// Snappy — quick and decisive. For confirm actions, chip taps.
  static const Curve snappy = Curves.easeOutQuint;

  /// Playful — slight overshoot. For success states, celebration.
  static const Curve playful = Curves.easeOutBack;

  /// Luxurious — long, elegant deceleration. For hero reveals.
  static const Curve luxurious = Cubic(0.16, 1, 0.3, 1);

  /// Spring — soft bounce back. For pressable elements.
  static const Curve spring = Curves.elasticOut;
}

/// Route transition builder for premium screen navigation.
///
/// Based on [CupertinoPageRoute] rather than a bare [PageRoute] so every
/// push keeps the real native iOS slide-in transition AND the
/// edge-swipe-to-go-back gesture (`popGestureEnabled`) — the single most
/// iconic native iOS navigation interaction. A subtle fade is layered on
/// top of the native transition for extra polish.
///
/// Usage:
///   Navigator.of(context).push(AppRoute(builder: (_) => SomeScreen()));
class AppRoute<T> extends CupertinoPageRoute<T> {
  AppRoute({
    required WidgetBuilder builder,
    bool fullscreenDialog = false,
  }) : super(builder: builder, fullscreenDialog: fullscreenDialog);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final native =
        super.buildTransitions(context, animation, secondaryAnimation, child);

    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.smooth,
      reverseCurve: Curves.easeInCubic,
    );

    return FadeTransition(opacity: curved, child: native);
  }
}

/// Forces iOS-style rubber-band scroll bounce on every platform, instead
/// of Flutter's default of clamping (Android) vs bouncing (iOS) scroll
/// physics depending on the running platform.
///
/// Usage: `MaterialApp(scrollBehavior: AppScrollBehavior(), ...)`
class AppScrollBehavior extends MaterialScrollBehavior {
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics();

  @override
  Widget buildOverscrollIndicator(
      BuildContext context, Widget child, ScrollableDetails details) {
    // No glow/stretch decoration — a clean bounce is the iOS feel.
    return child;
  }
}

/// Pressable scale widget — the shared micro-interaction primitive.
///
/// Wrap any tappable widget with this and it shrinks slightly on press
/// with a spring-back release. Use for buttons, cards, chips, list items.
///
/// Usage:
///   PressableScale(
///     onTap: () => doThing(),
///     child: MyCard(),
///   )
class PressableScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final Duration duration;
  final HitTestBehavior behavior;

  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.97,
    this.duration = const Duration(milliseconds: 120),
    this.behavior = HitTestBehavior.opaque,
  });

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: widget.duration,
      reverseDuration: const Duration(milliseconds: 180),
      vsync: this,
      lowerBound: 0.0,
      upperBound: 1.0,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onTapDown(TapDownDetails _) {
    if (widget.onTap != null) _controller.forward();
  }

  void _onTapUp(TapUpDetails _) => _controller.reverse();
  void _onTapCancel() => _controller.reverse();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: widget.onTap != null ? _onTapDown : null,
      onTapUp: widget.onTap != null ? _onTapUp : null,
      onTapCancel: widget.onTap != null ? _onTapCancel : null,
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final s = 1.0 - ((1.0 - widget.scale) * _controller.value);
          return Transform.scale(scale: s, child: child);
        },
        child: widget.child,
      ),
    );
  }
}
