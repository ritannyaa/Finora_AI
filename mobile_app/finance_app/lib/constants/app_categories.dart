import 'package:flutter/material.dart';

/// Transaction categories. Slugs must match the backend
/// (backend/pipelines/transaction.py CATEGORIES); budgets are stored
/// against these slugs, so only the labels are for display.
class AppCategories {
  AppCategories._();

  static const List<String> slugs = [
    'food',
    'groceries',
    'shopping',
    'transport',
    'travel',
    'bills',
    'entertainment',
    'health',
    'education',
    'transfers',
    'income',
    'other',
  ];

  static const Map<String, String> _labels = {
    'shopping': 'Shopping',
    'food': 'Food & Dining',
    'transport': 'Transportation',
    'entertainment': 'Entertainment',
    'bills': 'Bills & Utilities',
    'health': 'Healthcare',
    'education': 'Education',
    'travel': 'Travel',
    'groceries': 'Groceries',
    'transfers': 'Transfers',
    'income': 'Income',
    'other': 'Other',
  };

  static const Map<String, IconData> _icons = {
    'shopping': Icons.shopping_bag_outlined,
    'food': Icons.restaurant_outlined,
    'transport': Icons.directions_car_outlined,
    'entertainment': Icons.movie_outlined,
    'bills': Icons.receipt_long_outlined,
    'health': Icons.favorite_border,
    'education': Icons.school_outlined,
    'travel': Icons.flight_outlined,
    'groceries': Icons.local_grocery_store_outlined,
    'transfers': Icons.swap_horiz,
    'income': Icons.account_balance_wallet_outlined,
    'other': Icons.category_outlined,
  };

  static String label(String? slug) =>
      _labels[(slug ?? 'other').toLowerCase()] ?? 'Other';

  static IconData icon(String? slug) =>
      _icons[(slug ?? 'other').toLowerCase()] ?? Icons.category_outlined;
}
