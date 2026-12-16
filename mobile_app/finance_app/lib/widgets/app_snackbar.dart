import 'dart:async';

import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import 'glass_container.dart';

enum SnackSeverity { error, warning, success, info }

/// Frosted-glass toast, replacing the app's old flat-colored SnackBars —
/// the tint/icon communicate severity (error/warning/success/info)
/// against the same blur+tint+border language used everywhere else
/// (GlassContainer), instead of a plain solid rectangle.
///
/// Rendered as its own root [OverlayEntry] rather than through
/// ScaffoldMessenger/SnackBar: Scaffold always floats a SnackBar above
/// BOTH the bottom nav bar AND the floatingActionButton (whichever sits
/// higher), so with this app's tall two-button FAB stack the toast got
/// pushed up near the top of the screen instead of resting above the
/// nav bar. Owning the overlay lets it anchor to exactly one thing: the
/// floating nav bar.
class AppSnackBar {
  AppSnackBar._();

  static OverlayEntry? _currentEntry;
  static GlobalKey<_ToastState>? _currentKey;
  static Timer? _timer;

  static void show(
    BuildContext context,
    String message, {
    SnackSeverity severity = SnackSeverity.info,
  }) {
    _dismissCurrent();

    final overlay = Overlay.of(context, rootOverlay: true);
    final bottomMargin = Spacing.navBarClearance(context);
    final key = GlobalKey<_ToastState>();

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => _Toast(
        key: key,
        message: message,
        severity: severity,
        bottomMargin: bottomMargin,
      ),
    );

    _currentEntry = entry;
    _currentKey = key;
    overlay.insert(entry);

    _timer = Timer(const Duration(seconds: 3), _dismissCurrent);
  }

  static void _dismissCurrent() {
    _timer?.cancel();
    final entry = _currentEntry;
    final key = _currentKey;
    _currentEntry = null;
    _currentKey = null;
    if (entry == null) return;

    final state = key?.currentState;
    if (state == null) {
      entry.remove();
      return;
    }
    state.dismiss().then((_) => entry.remove());
  }

  static void error(BuildContext context, String message) =>
      show(context, message, severity: SnackSeverity.error);

  static void warning(BuildContext context, String message) =>
      show(context, message, severity: SnackSeverity.warning);

  static void success(BuildContext context, String message) =>
      show(context, message, severity: SnackSeverity.success);

  static void info(BuildContext context, String message) =>
      show(context, message, severity: SnackSeverity.info);
}

class _Toast extends StatefulWidget {
  final String message;
  final SnackSeverity severity;
  final double bottomMargin;

  const _Toast({
    required super.key,
    required this.message,
    required this.severity,
    required this.bottomMargin,
  });

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..forward();

  Future<void> dismiss() => _controller.reverse();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 16,
      right: 16,
      bottom: widget.bottomMargin,
      child: FadeTransition(
        opacity: _controller,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.3),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic)),
          child: Material(
            color: Colors.transparent,
            child: _SnackContent(message: widget.message, severity: widget.severity),
          ),
        ),
      ),
    );
  }
}

class _SnackContent extends StatelessWidget {
  final String message;
  final SnackSeverity severity;

  const _SnackContent({required this.message, required this.severity});

  Color get _color {
    switch (severity) {
      case SnackSeverity.error:
        return AppColors.error;
      case SnackSeverity.warning:
        return AppColors.warning;
      case SnackSeverity.success:
        return AppColors.primary;
      case SnackSeverity.info:
        return AppColors.info;
    }
  }

  IconData get _icon {
    switch (severity) {
      case SnackSeverity.error:
        return Icons.error_outline;
      case SnackSeverity.warning:
        return Icons.warning_amber_rounded;
      case SnackSeverity.success:
        return Icons.check_circle_outline;
      case SnackSeverity.info:
        return Icons.info_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    return GlassContainer(
      color: color,
      borderRadius: Radii.lgAll,
      blurSigma: 18,
      tintOpacityStart: 0.26,
      tintOpacityEnd: 0.12,
      borderOpacity: 0.24,
      boxShadow: AppShadows.coloredGlow(color, opacity: 0.18),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Icon(_icon, color: color, size: 20),
          Spacing.hMd,
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
