import 'package:flutter/material.dart';

/// Best-effort icon for a merchant/description string — used anywhere a
/// transaction or activity row needs a quick visual identifier.
IconData merchantIcon(String name) {
  final m = name.toLowerCase();
  if (m.contains('netflix') || m.contains('hotstar') || m.contains('prime')) {
    return Icons.movie_outlined;
  }
  if (m.contains('spotify') || m.contains('music')) return Icons.music_note;
  if (m.contains('uber') || m.contains('ola') || m.contains('cab')) {
    return Icons.directions_car_outlined;
  }
  if (m.contains('cafe') || m.contains('coffee') || m.contains('starbucks')) {
    return Icons.local_cafe_outlined;
  }
  if (m.contains('swiggy') || m.contains('zomato') || m.contains('food') ||
      m.contains('restaurant')) {
    return Icons.restaurant_outlined;
  }
  if (m.contains('amazon') || m.contains('flipkart') || m.contains('shop')) {
    return Icons.shopping_bag_outlined;
  }
  if (m.contains('gym') || m.contains('fitness')) return Icons.fitness_center_outlined;
  return Icons.receipt_long_outlined;
}
