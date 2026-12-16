import 'package:flutter/material.dart';
import 'app_colors.dart';

/// Typography scale for the app.
///
/// Design principles:
/// - Only 7 styles across the entire app for consistency
/// - Letter-spacing tuned per-size for optical readability
/// - Line-heights calculated for comfortable reading
/// - Every screen uses AppText.xyz, never inline TextStyles
///
/// Font sizes follow a "modular scale" (roughly 1.2x ratio between steps).
class AppText {
  AppText._();

  /// Display: 40px — huge hero numbers (score ring, big amounts).
  /// Use for: dashboard totals, score circles, single hero digits.
  static const TextStyle display = TextStyle(
    fontSize: 40,
    fontWeight: FontWeight.w800,
    color: AppColors.textPrimary,
    height: 1.0,
    letterSpacing: -1.2,
  );

  /// H1: 28px — screen-level titles, welcome messages.
  static const TextStyle h1 = TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    height: 1.15,
    letterSpacing: -0.5,
  );

  /// H2: 22px — card headlines, section heroes.
  static const TextStyle h2 = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    height: 1.2,
    letterSpacing: -0.3,
  );

  /// Title: 16px — card titles, list headers.
  static const TextStyle title = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
    height: 1.3,
    letterSpacing: -0.1,
  );

  /// Body: 14px — the workhorse. Paragraphs, descriptions, values.
  static const TextStyle body = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: AppColors.textPrimary,
    height: 1.45,
  );

  /// Caption: 12px — helper text, timestamps, secondary info.
  static const TextStyle caption = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
    height: 1.4,
  );

  /// Label: 11px — pills, badges, section eyebrows. UPPERCASE-friendly.
  static const TextStyle label = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    color: AppColors.textSecondary,
    height: 1.2,
    letterSpacing: 0.6,
  );

  // ==========================================================
  // Convenience: color overrides without rewriting the whole style
  // ==========================================================
  static TextStyle displayOn(Color color) =>
      display.copyWith(color: color);
  static TextStyle h1On(Color color) => h1.copyWith(color: color);
  static TextStyle h2On(Color color) => h2.copyWith(color: color);
  static TextStyle titleOn(Color color) => title.copyWith(color: color);
  static TextStyle bodyOn(Color color) => body.copyWith(color: color);
  static TextStyle captionOn(Color color) =>
      caption.copyWith(color: color);
  static TextStyle labelOn(Color color) => label.copyWith(color: color);
}
