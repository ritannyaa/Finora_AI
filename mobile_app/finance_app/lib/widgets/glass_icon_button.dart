import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import 'glass_container.dart';

/// Small frosted circle button for a single icon action — the top-bar
/// scan/refresh buttons across screens share this look.
class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final Color iconColor;
  final double size;
  final double iconSize;

  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.color = AppColors.primary,
    this.iconColor = AppColors.textPrimary,
    this.size = 40,
    this.iconSize = 18,
  });

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      child: GlassContainer(
        circle: true,
        color: color,
        blurSigma: 12,
        tintOpacityStart: 0.16,
        tintOpacityEnd: 0.05,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, size: iconSize, color: iconColor),
        ),
      ),
    );
  }
}
