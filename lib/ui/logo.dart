import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// The Zeravi mark: an eight-pointed tile whose Z is two interlocking pieces.
/// Same geometry as packaging/linux/zeravi.svg, on a 128 unit grid.
class ZLogo extends StatelessWidget {
  const ZLogo({super.key, this.size = 28});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Zeravi',
    child: CustomPaint(size: Size.square(size), painter: const _LogoPainter()),
  );
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  static const _top = [
    Offset(36, 36),
    Offset(92, 36),
    Offset(92, 50.5),
    Offset(77.1, 62),
    Offset(56.1, 62),
    Offset(71, 50.5),
    Offset(36, 50.5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 128);
    final gold = Paint()..color = const Color(0xffe2a93b);
    final lapis = Paint()..color = const Color(0xff2c48c8);
    final tile = RRect.fromRectAndRadius(
      Rect.fromCircle(center: Offset.zero, radius: 43),
      const Radius.circular(2),
    );
    canvas.save();
    canvas.translate(64, 64);
    canvas.rotate(math.pi / 4);
    canvas.drawRRect(tile, gold);
    canvas.rotate(-math.pi / 4);
    canvas.drawRRect(tile, lapis);
    canvas.restore();
    canvas.drawPath(
      Path()..addPolygon(_top, true),
      Paint()..color = Colors.white,
    );
    canvas.drawPath(
      Path()..addPolygon([
        for (final point in _top) Offset(128 - point.dx, 128 - point.dy),
      ], true),
      Paint()..color = const Color(0xff5fe0e6),
    );
  }

  @override
  bool shouldRepaint(_LogoPainter old) => false;
}

/// Faint lattice of eight-pointed stars, fading in from the left.
class TilePattern extends StatelessWidget {
  const TilePattern({super.key, required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.infinite, painter: _TilePainter(color));
}

class _TilePainter extends CustomPainter {
  const _TilePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 52.0, half = 15.5;
    final star = Path();
    for (final turn in [0.0, math.pi / 4]) {
      star.addPolygon([
        for (var i = 0; i < 4; i++)
          Offset.fromDirection(
            turn + math.pi / 4 + i * math.pi / 2,
            half * math.sqrt2,
          ),
      ], true);
    }
    canvas.clipRect(Offset.zero & size);
    final reach = half * math.sqrt2;
    for (var x = size.width + 8; x > -step; x -= step) {
      final strength = ((x / size.width - .35) / .65).clamp(0.0, 1.0);
      if (strength == 0) break;
      final line = Paint()
        ..color = color.withValues(alpha: color.a * strength)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.miter;
      for (
        var y = size.height / 2 - step * 2;
        y < size.height + step;
        y += step
      ) {
        canvas.drawPath(star.shift(Offset(x, y)), line);
        // Short bars join each star to its neighbours, as in strapwork.
        canvas.drawLine(
          Offset(x + reach, y),
          Offset(x + step - reach, y),
          line,
        );
        canvas.drawLine(
          Offset(x, y + reach),
          Offset(x, y + step - reach),
          line,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TilePainter old) => old.color != color;
}
