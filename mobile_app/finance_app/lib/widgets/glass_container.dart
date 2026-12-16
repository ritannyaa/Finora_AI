import 'dart:ui';

import 'package:flutter/material.dart';

/// A frosted "glass" panel — backdrop blur + translucent tint + hairline
/// border. Reserve this for elements that float above the app's ambient
/// background glow (hero cards, stat tiles, banners, floating buttons).
///
/// Avoid it on dense scrollable data (transaction lists, forms) — legibility
/// of financial figures matters more there than atmosphere, so those stay
/// on solid surfaces.
class GlassContainer extends StatelessWidget {
  final Widget child;
  final Color color;
  /// Optional second hue for the tint gradient's far corner — leave null
  /// for the usual single-color glass look. Pass a different color (e.g.
  /// gold) to get a genuine two-tone tint instead of one flat hue, for
  /// elements that need to stand apart from ordinary single-color cards.
  final Color? secondaryColor;
  final EdgeInsetsGeometry? padding;
  final BorderRadius? borderRadius;
  final bool circle;
  final double blurSigma;
  final double tintOpacityStart;
  final double tintOpacityEnd;
  final double borderOpacity;
  final List<BoxShadow>? boxShadow;

  const GlassContainer({
    super.key,
    required this.child,
    required this.color,
    this.secondaryColor,
    this.padding,
    this.borderRadius,
    this.circle = false,
    this.blurSigma = 18,
    this.tintOpacityStart = 0.20,
    this.tintOpacityEnd = 0.06,
    this.borderOpacity = 0.14,
    this.boxShadow,
  }) : assert(circle || borderRadius != null,
            'borderRadius is required unless circle: true');

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            color.withOpacity(tintOpacityStart),
            (secondaryColor ?? color).withOpacity(tintOpacityEnd),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : borderRadius,
        border: Border.all(color: Colors.white.withOpacity(borderOpacity)),
        boxShadow: boxShadow,
      ),
      child: child,
    );

    final blurred = BackdropFilter(
      filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
      child: content,
    );

    return circle
        ? ClipOval(child: blurred)
        : ClipRRect(borderRadius: borderRadius!, child: blurred);
  }
}
