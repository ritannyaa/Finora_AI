import 'package:flutter/material.dart';
import 'app_colors.dart';

/// Spacing scale — 4-point grid.
///
/// Use these consts anywhere you'd use a magic number:
///   Padding(padding: EdgeInsets.all(Spacing.md), ...)
///   SizedBox(height: Spacing.lg)
///
/// Why: consistent rhythm across the app. Every screen breathes the same way.
class Spacing {
  Spacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;

  // Common convenience widgets
  static const Widget gapXs = SizedBox(height: xs, width: xs);
  static const Widget gapSm = SizedBox(height: sm, width: sm);
  static const Widget gapMd = SizedBox(height: md, width: md);
  static const Widget gapLg = SizedBox(height: lg, width: lg);
  static const Widget gapXl = SizedBox(height: xl, width: xl);
  static const Widget gapXxl = SizedBox(height: xxl, width: xxl);

  // Vertical-only gaps (most common in Column layouts)
  static const Widget vXs = SizedBox(height: xs);
  static const Widget vSm = SizedBox(height: sm);
  static const Widget vMd = SizedBox(height: md);
  static const Widget vLg = SizedBox(height: lg);
  static const Widget vXl = SizedBox(height: xl);
  static const Widget vXxl = SizedBox(height: xxl);

  // Horizontal-only gaps (Row layouts)
  static const Widget hXs = SizedBox(width: xs);
  static const Widget hSm = SizedBox(width: sm);
  static const Widget hMd = SizedBox(width: md);
  static const Widget hLg = SizedBox(width: lg);

  // Standard page paddings
  static const EdgeInsets pageHorizontal =
      EdgeInsets.symmetric(horizontal: lg);
  static const EdgeInsets pageAll = EdgeInsets.all(lg);
  static const EdgeInsets card = EdgeInsets.all(lg);
  static const EdgeInsets cardCompact = EdgeInsets.all(md);

  /// Height of the floating bottom nav bar itself (pill + its own
  /// bottom margin), excluding the device safe-area inset — mirrors
  /// _GlassNavBar's layout in home_screen.dart: 22 (icon) + 20 (item
  /// padding) + 16 (pill padding) + 0 (outer bottom margin) = 58.
  /// If that widget's padding/icon size ever changes, update this too.
  static const double navBarHeight = 58;

  /// _GlassNavBar wraps itself in SafeArea(bottom: false) and instead
  /// uses this fixed margin between the pill and the screen edge —
  /// mirrors its own EdgeInsets.fromLTRB(16, 0, 16, 18). It deliberately
  /// does NOT scale with the device's safe-area inset, so clearance
  /// below must match this fixed value, not MediaQuery padding.
  static const double navBarBottomMargin = 18;

  /// What each tab's scrollable content should use as bottom padding
  /// so the last item can scroll fully clear of the floating nav bar
  /// (not permanently hidden behind it) while everything above it still
  /// scrolls naturally behind/under the bar's frosted glass.
  static double navBarClearance(BuildContext context) =>
      navBarHeight + navBarBottomMargin;
}

/// Border radius scale.
///
/// Design principle: never use arbitrary radii.
/// Small (chips, badges), medium (cards, buttons), large (hero cards, modals).
class Radii {
  Radii._();

  static const double xs = 6;
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;
  static const double xl = 28;
  static const double pill = 999;

  static const BorderRadius xsAll = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlAll = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius pillAll =
      BorderRadius.all(Radius.circular(pill));
}

/// Elevation scale — 3 shadow presets.
///
/// - soft: whisper shadow for cards resting on the surface
/// - raised: cards that lift slightly (interactive)
/// - floating: modals, floating buttons
class AppShadows {
  AppShadows._();

  /// Soft, resting shadow (default for cards).
  static List<BoxShadow> soft = [
    BoxShadow(
      color: Colors.black.withOpacity(0.15),
      blurRadius: 12,
      offset: const Offset(0, 4),
    ),
  ];

  /// Raised shadow (cards that feel "up" from background).
  static List<BoxShadow> raised = [
    BoxShadow(
      color: Colors.black.withOpacity(0.25),
      blurRadius: 20,
      offset: const Offset(0, 8),
    ),
  ];

  /// Floating shadow (modals, chat FAB).
  static List<BoxShadow> floating = [
    BoxShadow(
      color: Colors.black.withOpacity(0.35),
      blurRadius: 30,
      offset: const Offset(0, 12),
    ),
  ];

  /// Green primary glow (for hero CTAs).
  static List<BoxShadow> primaryGlow = [
    BoxShadow(
      color: AppColors.primary.withOpacity(0.4),
      blurRadius: 24,
      offset: const Offset(0, 10),
    ),
  ];

  /// Colored glow — parameterized for cards that echo a status color.
  static List<BoxShadow> coloredGlow(Color color, {double opacity = 0.25}) => [
        BoxShadow(
          color: color.withOpacity(opacity),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ];
}
