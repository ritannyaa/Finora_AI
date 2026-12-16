import 'package:flutter/material.dart';

/// Finora's AI mark ("Neural F"): the F of Finora drawn as circuit traces,
/// each stroke ending in a node.
///
/// Behaves like [Icon]: `size` and `color` fall back to the ambient
/// [IconTheme], and when a parent forces a bigger box (e.g. a 56×56
/// Container) the mark stays at `size` and is centred inside it.
/// Drawn on a 24×24 grid inside Material's 2px safe zone so it sits at the
/// same visual weight as the app's other rounded Material icons.
class FinoraAiIcon extends StatelessWidget {
  const FinoraAiIcon({super.key, this.size, this.color});

  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final iconSize = size ?? theme.size ?? 24;
    final iconColor = color ?? theme.color ?? Colors.white;
    return Semantics(
      label: 'Finora AI',
      child: SizedBox.square(
        dimension: iconSize,
        child: Center(
          child: SizedBox.square(
            dimension: iconSize,
            child: CustomPaint(painter: _NeuralFPainter(iconColor)),
          ),
        ),
      ),
    );
  }
}

class _NeuralFPainter extends CustomPainter {
  _NeuralFPainter(this.color);

  final Color color;

  // 24-grid geometry, optically centred (ink spans ~4.8–19.3 × 3–21).
  static const _stemX = 5.8;
  static const _topY = 4.0;
  static const _midY = 11.2;
  static const _r = 1.7; // node radius
  static const _bottomNode = Offset(_stemX, 18.3);
  static const _topNode = Offset(16.6, _topY);
  static const _midNode = Offset(14.3, _midY);

  @override
  void paint(Canvas canvas, Size size) {
    final px = size.shortestSide;
    canvas.save();
    canvas.scale(px / 24);

    // Thicker strokes at small sizes keep the mark from looking faint.
    final strokeWidth = px < 20 ? 2.3 : 2.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final traces = Path()
      ..moveTo(_stemX, _bottomNode.dy - _r)
      ..lineTo(_stemX, _topY)
      ..lineTo(_topNode.dx - _r, _topY)
      ..moveTo(_stemX, _midY)
      ..lineTo(_midNode.dx - _r, _midY);
    canvas.drawPath(traces, stroke);

    // Rings from 16px up; below that they'd blur, so use solid dots.
    final tiny = px < 16;
    final nodePaint = tiny
        ? (Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true)
        : stroke;
    final nodeRadius = tiny ? _r + strokeWidth / 2 : _r;
    for (final node in const [_bottomNode, _topNode, _midNode]) {
      canvas.drawCircle(node, nodeRadius, nodePaint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_NeuralFPainter old) => old.color != color;
}
