import 'package:flutter/material.dart';

/// Modern dark theme — a richer "banknote" green paired with a gold
/// accent for wealth/premium moments, like upmarket banking apps.
class AppColors {
  AppColors._();

  // Primary green — deeper and less neon than the old mint, closer to
  // a banknote emerald. Still vibrant enough to read clearly on near-black.
  static const Color primary = Color(0xFF10B981);
  static const Color primaryDark = Color(0xFF059669);
  static const Color primaryLight = Color(0xFF34D399);

  // Gold accent — reserved for wealth/premium moments (savings, top
  // merchant, elite health scores), not a general-purpose brand color.
  static const Color gold = Color(0xFFF59E0B);
  static const Color goldDark = Color(0xFFD97706);
  static const Color goldLight = Color(0xFFFCD34D);

  // Backgrounds - almost black
  static const Color background = Color(0xFF0F1419);
  static const Color surface = Color(0xFF1A1F26);
  static const Color cardBackground = Color(0xFF1F252D);
  static const Color elevated = Color(0xFF252B33);

  // Text
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFA0A0A8);
  static const Color textHint = Color(0xFF6B6B73);
  static const Color textOnPrimary = Color(0xFF0F1419);

  // Status colors
  static const Color success = primary;
  static const Color warning = Color(0xFFFFB800);
  static const Color error = Color(0xFFFF4D6D);
  static const Color info = Color(0xFF4D8FFF);

  // Category colors
  static const Color food = Color(0xFFFF6B6B);
  static const Color transport = Color(0xFF4D8FFF);
  static const Color shopping = Color(0xFFB983FF);
  static const Color entertainment = Color(0xFFFFB800);
  static const Color health = primary;
  static const Color education = Color(0xFF00D9E0);
  static const Color bills = Color(0xFFFF8A3D);
  static const Color groceries = Color(0xFF7BD389);
  static const Color travel = Color(0xFF5CC8FF);
  static const Color transfers = Color(0xFF8C9BAB);
  static const Color income = primary;
  static const Color other = Color(0xFFA0A0A8);

  // Gradients
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [primary, primaryDark],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient goldGradient = LinearGradient(
    colors: [gold, goldDark],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient cardGradient = LinearGradient(
    colors: [Color(0xFF1F252D), Color(0xFF252B33)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // Ambient glow behind the dashboard — a whisper of green fading to
  // near-black, echoing premium banking-app hero screens.
  static const RadialGradient backgroundGlow = RadialGradient(
    center: Alignment(-0.6, -1.0),
    radius: 1.4,
    colors: [Color(0xFF0F2A20), background],
    stops: [0.0, 0.65],
  );

  // Borders
  static const Color border = Color(0xFF2E3540);
  static const Color borderFocus = primary;
  static const Color divider = Color(0xFF252B33);

  static Color getCategoryColor(String category) {
    switch (category.toLowerCase()) {
      case 'food': return food;
      case 'transport': return transport;
      case 'shopping': return shopping;
      case 'entertainment': return entertainment;
      case 'health': return health;
      case 'education': return education;
      case 'bills': return bills;
      case 'groceries': return groceries;
      case 'travel': return travel;
      case 'transfers': return transfers;
      case 'income': return income;
      default: return other;
    }
  }
}
