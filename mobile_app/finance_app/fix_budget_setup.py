"""
Fix budget_setup_screen.dart:
1. String _icon(category) -> IconData _icon(category)  (line ~445)
2. String get _icon -> IconData get _icon              (line ~703)
3. Text(_icon, ...) -> Icon(_icon, ...) at line 730
4. Loading messages -> no emoji
5. Optional: soften the rotating spinner (keep it, just cleaner)
"""
from pathlib import Path

p = Path("lib/screens/budget_setup_screen.dart")
s = p.read_text()

# --- 1. First getter (takes category arg) ------------------
old1 = """  String _icon(String category) {
    switch (category.toLowerCase()) {
      case 'food': return '\U0001F37D\uFE0F';
      case 'transport': return '\U0001F697';
      case 'shopping': return '\U0001F6CD\uFE0F';
      case 'entertainment': return '\U0001F3AC';
      case 'health': return '\U0001F48A';
      case 'education': return '\U0001F4DA';"""
new1 = """  IconData _icon(String category) {
    switch (category.toLowerCase()) {
      case 'food': return Icons.restaurant;
      case 'transport': return Icons.directions_car;
      case 'shopping': return Icons.shopping_bag;
      case 'entertainment': return Icons.movie_outlined;
      case 'health': return Icons.medical_services;
      case 'education': return Icons.school;"""
if old1 in s:
    s = s.replace(old1, new1)
    print("1. First _icon getter -> IconData")
else:
    print("1. SKIP (first getter block not matched exactly)")

# Any default return in the first getter (varies by file structure) - safe swap
s = s.replace(
    "      case 'other': return '\U0001F4E6';\n      default: return '\U0001F4B0';",
    "      case 'other': return Icons.inventory_2;\n      default: return Icons.savings;",
)

# --- 2. Second class getter --------------------------------
old2 = """  String get _icon {
    switch (category.category.toLowerCase()) {
      case 'food': return '\U0001F37D\uFE0F';
      case 'transport': return '\U0001F697';
      case 'shopping': return '\U0001F6CD\uFE0F';
      case 'entertainment': return '\U0001F3AC';
      case 'health': return '\U0001F48A';
      case 'education': return '\U0001F4DA';"""
new2 = """  IconData get _icon {
    switch (category.category.toLowerCase()) {
      case 'food': return Icons.restaurant;
      case 'transport': return Icons.directions_car;
      case 'shopping': return Icons.shopping_bag;
      case 'entertainment': return Icons.movie_outlined;
      case 'health': return Icons.medical_services;
      case 'education': return Icons.school;"""
if old2 in s:
    s = s.replace(old2, new2)
    print("2. Class _icon getter -> IconData")
else:
    # Try alternate: maybe category getter is `String get _icon {` with no
    # `category.category` — try lighter variant
    print("2. Class getter: exact block not matched. May need manual check.")

# --- 3. Text(_icon, ...) -> Icon(_icon, ...) ---------------
patch3 = (
    "Text(_icon, style: const TextStyle(fontSize: 24)),",
    "Icon(_icon, size: 24, color: AppColors.primary),",
)
if patch3[0] in s:
    s = s.replace(patch3[0], patch3[1])
    print("3. Text(_icon) -> Icon(_icon)")
else:
    print("3. SKIP (Text(_icon) call site not found)")

# --- 4. Loading messages: strip emojis ---------------------
old_msgs = """  final List<String> _messages = [
    '\U0001F914 Analyzing your profile...',
    '\U0001F9E0 Calculating optimal amounts...',
    '\u2728 Generating personalized budget...',
    '\U0001F3AF Optimizing for your goals...',
  ];"""
new_msgs = """  final List<String> _messages = [
    'Analyzing your profile...',
    'Calculating optimal amounts...',
    'Generating personalized budget...',
    'Optimizing for your goals...',
  ];"""
if old_msgs in s:
    s = s.replace(old_msgs, new_msgs)
    print("4. Loading messages: emojis stripped")
else:
    print("4. SKIP (messages list not matched exactly)")

# --- 5. Polish: use Icons.auto_awesome (already there) -----
# The existing animation is fine — rotating gradient circle with white sparkle
# icon inside. Only issue was the emoji captions, which we just fixed.
# Nothing to change here.

p.write_text(s)
print("\nAll patches applied. Verify with grep, then hot restart (R).")
