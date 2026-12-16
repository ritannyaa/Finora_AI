import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';

/// A solid placeholder block. Pair with [Shimmer] (one wrapper per
/// screen) for the moving-highlight loading effect.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final BorderRadius borderRadius;

  const SkeletonBox({
    super.key,
    this.width,
    this.height = 14,
    this.borderRadius = Radii.xsAll,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.elevated,
        borderRadius: borderRadius,
      ),
    );
  }
}

/// A solid placeholder circle — for avatars / icon badges.
class SkeletonCircle extends StatelessWidget {
  final double size;

  const SkeletonCircle({super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: AppColors.elevated,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// A rounded-rect placeholder "card" — the shape most skeleton screens
/// are built from. Pass [child] to lay bones out inside it, or leave it
/// blank and set [height] for a plain block.
class SkeletonCard extends StatelessWidget {
  final double? height;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;
  final Widget? child;

  const SkeletonCard({
    super.key,
    this.height,
    this.padding = const EdgeInsets.all(Spacing.lg),
    this.borderRadius = Radii.lgAll,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: child == null ? height : null,
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: borderRadius,
      ),
      child: child,
    );
  }
}
