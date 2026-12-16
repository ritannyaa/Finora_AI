"""
Icon Fixes: Replaces emoji strings with Material Icon names in helper methods,
then updates the display sites to render Icon() widgets instead of Text().

Run from: mobile_app/finance_app/
Usage:    python3 apply_icon_fixes.py
"""
import re
from pathlib import Path

ROOT = Path.cwd()
LIB = ROOT / "lib"

def patch(path: Path, old: str, new: str, must_find: bool = True) -> bool:
    text = path.read_text()
    if old not in text:
        if must_find:
            print(f"  SKIP {path.name}: pattern not found (already patched?)")
        return False
    path.write_text(text.replace(old, new, 1))
    print(f"  OK   {path.name}")
    return True

print("Applying icon fixes...\n")

# ============================================================
# FILE 1: lib/models/subscription_model.dart
# Change: `String get icon` -> `IconData get icon` (Material Icons)
# ============================================================
print("1. lib/models/subscription_model.dart")
sub_model = LIB / "models" / "subscription_model.dart"
old_sub = """  String get icon {
    final m = merchant.toLowerCase();
    if (m.contains('netflix')) return '\U0001F3AC';
    if (m.contains('spotify')) return '\U0001F3B5';
    if (m.contains('hotstar') || m.contains('prime')) return '\U0001F37F';
    if (m.contains('youtube')) return '\U0001F4FA';
    if (m.contains('gym')) return '\U0001F3CB\ufe0f';
    if (m.contains('uber') || m.contains('ola')) return '\U0001F697';
    if (m.contains('swiggy') || m.contains('zomato')) return '\U0001F354';
    if (m.contains('amazon')) return '\U0001F4E6';
    if (m.contains('flipkart')) return '\U0001F6CD\ufe0f';
    return '\U0001F504';
  }"""

new_sub = """  IconData get icon {
    final m = merchant.toLowerCase();
    if (m.contains('netflix')) return Icons.movie_outlined;
    if (m.contains('spotify')) return Icons.music_note;
    if (m.contains('hotstar') || m.contains('prime')) return Icons.tv;
    if (m.contains('youtube')) return Icons.smart_display;
    if (m.contains('gym')) return Icons.fitness_center;
    if (m.contains('uber') || m.contains('ola')) return Icons.directions_car;
    if (m.contains('swiggy') || m.contains('zomato')) return Icons.restaurant;
    if (m.contains('amazon')) return Icons.local_shipping;
    if (m.contains('flipkart')) return Icons.shopping_bag;
    return Icons.autorenew;
  }"""

# Add flutter import at top if missing
sub_text = sub_model.read_text()
if "package:flutter/material.dart" not in sub_text:
    sub_text = "import 'package:flutter/material.dart';\n" + sub_text
    sub_model.write_text(sub_text)
    print("  OK   added flutter import")
patch(sub_model, old_sub, new_sub)

# ============================================================
# FILE 2: lib/models/savings_model.dart
# Same treatment for RoundUp icon getter
# ============================================================
print("\n2. lib/models/savings_model.dart")
sav_model = LIB / "models" / "savings_model.dart"
old_sav = """  String get icon {
    final m = (merchant ?? '').toLowerCase();
    if (m.contains('netflix')) return '\U0001F3AC';
    if (m.contains('spotify')) return '\U0001F3B5';
    if (m.contains('hotstar')) return '\U0001F37F';
    if (m.contains('gym')) return '\U0001F3CB\ufe0f';
    if (m.contains('uber') || m.contains('ola')) return '\U0001F697';
    if (m.contains('coffee') || m.contains('starbucks')) return '\u2615';
    if (m.contains('food') || m.contains('swiggy') || m.contains('zomato')) return '\U0001F354';
    if (m.contains('amazon') || m.contains('flipkart')) return '\U0001F6CD\ufe0f';
    return '\U0001F4B3';
  }"""

new_sav = """  IconData get icon {
    final m = (merchant ?? '').toLowerCase();
    if (m.contains('netflix')) return Icons.movie_outlined;
    if (m.contains('spotify')) return Icons.music_note;
    if (m.contains('hotstar')) return Icons.tv;
    if (m.contains('gym')) return Icons.fitness_center;
    if (m.contains('uber') || m.contains('ola')) return Icons.directions_car;
    if (m.contains('coffee') || m.contains('starbucks')) return Icons.local_cafe;
    if (m.contains('food') || m.contains('swiggy') || m.contains('zomato')) return Icons.restaurant;
    if (m.contains('amazon') || m.contains('flipkart')) return Icons.shopping_bag;
    return Icons.credit_card;
  }"""

sav_text = sav_model.read_text()
if "package:flutter/material.dart" not in sav_text:
    sav_text = "import 'package:flutter/material.dart';\n" + sav_text
    sav_model.write_text(sav_text)
    print("  OK   added flutter import")
patch(sav_model, old_sav, new_sav)

# ============================================================
# FILE 3: lib/screens/budget_screen.dart
# 3a. Category icon getter: String -> IconData
# 3b. Category row: Text(_icon) -> Icon(_icon)
# 3c. Total budget card: Text(total.statusEmoji) -> Icon based on status
# 3d. Verdict labels: strip emojis
# ============================================================
print("\n3. lib/screens/budget_screen.dart")
budget = LIB / "screens" / "budget_screen.dart"

# 3a. Category icon getter
old_cat = """  String get _icon {
    switch (category.category.toLowerCase()) {
      case 'food': return '\U0001F37D\ufe0f';
      case 'transport': return '\U0001F697';
      case 'shopping': return '\U0001F6CD\ufe0f';
      case 'entertainment': return '\U0001F3AC';
      case 'health': return '\U0001F48A';
      case 'education': return '\U0001F4DA';
      case 'other': return '\U0001F4E6';
      default: return '\U0001F4B0';
    }
  }"""

new_cat = """  IconData get _icon {
    switch (category.category.toLowerCase()) {
      case 'food': return Icons.restaurant;
      case 'transport': return Icons.directions_car;
      case 'shopping': return Icons.shopping_bag;
      case 'entertainment': return Icons.movie_outlined;
      case 'health': return Icons.medical_services;
      case 'education': return Icons.school;
      case 'other': return Icons.inventory_2;
      default: return Icons.savings;
    }
  }"""
patch(budget, old_cat, new_cat)

# 3b. Category row rendering
patch(
    budget,
    "Text(_icon, style: const TextStyle(fontSize: 20)),",
    "Icon(_icon, size: 20, color: AppColors.primary),",
)

# 3c. Total budget card status emoji
patch(
    budget,
    "Text(total.statusEmoji, style: const TextStyle(fontSize: 18)),",
    "Icon(_statusIcon(total.status), size: 18, color: Colors.white),",
)

# Add a status->icon helper if not already present
budget_text = budget.read_text()
if "_statusIcon(" not in budget_text:
    helper = """
IconData _statusIcon(String status) {
  switch (status) {
    case 'over_budget': return Icons.warning_amber_rounded;
    case 'warning': return Icons.trending_up;
    case 'on_track': return Icons.check_circle_outline;
    case 'under_spending': return Icons.eco;
    case 'good': return Icons.check_circle_outline;
    default: return Icons.help_outline;
  }
}
"""
    # Insert helper before the first `class ` in the file (after imports)
    m = re.search(r"^class ", budget_text, re.MULTILINE)
    if m:
        idx = m.start()
        budget.write_text(budget_text[:idx] + helper + "\n" + budget_text[idx:])
        print("  OK   added _statusIcon helper")

# 3d. Verdict labels — drop emojis, keep plain text (colored badge already provides visual)
patch(budget, "case 'keep': return '\u2705 Keep';", "case 'keep': return 'Keep';")
patch(budget, "case 'review': return '\u26a0\ufe0f Review';", "case 'review': return 'Review';")
patch(budget, "case 'cancel': return '\u274c Cancel';", "case 'cancel': return 'Cancel';")
patch(budget, "default: return '\U0001F916 AI Verdict';", "default: return 'AI Verdict';")

# 3e. Subscription row: change Text(sub.icon) -> Icon(sub.icon)
# The subscription card renders Text(sub.icon). Find and replace.
patch(
    budget,
    "Text(sub.icon, style: const TextStyle(fontSize: 24)),",
    "Icon(sub.icon, size: 24, color: AppColors.primary),",
    must_find=False,  # may not exist if layout differs
)

# ============================================================
# FILE 4: lib/screens/savings_screen.dart
# 4a. Round-up row: Text(r.icon) -> Icon(r.icon)
# 4b. Feature row (Text(icon)) at line 194 -> use goal-style icon
# 4c. Goal card header icon (Text(goal.icon)) -> Icon(iconForKey)
# ============================================================
print("\n4. lib/screens/savings_screen.dart")
savings = LIB / "screens" / "savings_screen.dart"

# 4a. Recent round-ups: Text(r.icon, fontSize: 24) -> Icon(r.icon, size: 24)
patch(
    savings,
    "Text(r.icon, style: const TextStyle(fontSize: 24)),",
    "Icon(r.icon, size: 24, color: AppColors.primary),",
)

# 4c. Goal card icon (goal.icon is stored String key). Use SavingsSetupScreen.iconForKey
# First, make sure the import exists.
savings_text = savings.read_text()
if "savings_setup_screen.dart" not in savings_text:
    # Add import right after existing imports
    savings_text = savings_text.replace(
        "import 'savings_setup_screen.dart';",
        "import 'savings_setup_screen.dart';",
    )
    # If the import wasn't there at all, add it
    if "savings_setup_screen.dart" not in savings_text:
        savings_text = "import 'savings_setup_screen.dart';\n" + savings_text
        savings.write_text(savings_text)
        print("  OK   added savings_setup_screen import")

patch(
    savings,
    "Text(goal.icon, style: const TextStyle(fontSize: 40)),",
    "Icon(_SavingsSetupScreenState.iconForKey(goal.icon), size: 40, color: Colors.white),",
    must_find=False,
)

# 4b. Feature row uses String icon param. Keep it as text label (small emojis in
# tips section) — this is the "Set a goal / Auto round-up / Watch it grow" list.
# Those don't render broken based on the test — skip unless reported.

print("\nDone. Now hot restart (R) in the flutter terminal.")
print("If any 'SKIP' messages appeared above, share them and we'll investigate.")
