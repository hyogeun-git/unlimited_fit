import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 앱 아이콘과 같은 모양: 손잡이가 ∞ 인 덤벨
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 88, this.tile = true});

  /// 한 변 크기
  final double size;

  /// true: 앱 아이콘처럼 어두운 둥근 사각형 위에 / false: 덤벨만
  final bool tile;

  @override
  Widget build(BuildContext context) {
    final mark = CustomPaint(
      size: Size.square(size),
      painter: _DumbbellInfinityPainter(
        body: tile ? const Color(0xFFF2F5F8) : AppColors.white,
        infinity: tile ? const Color(0xFF5AB8F0) : AppColors.neon,
      ),
    );
    if (!tile) return mark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.23),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF252932), Color(0xFF16181D)],
        ),
        border: Border.all(color: const Color(0x1AFFFFFF)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF5AB8F0).withValues(alpha: 0.28),
            blurRadius: size * 0.35,
            spreadRadius: -size * 0.05,
          ),
        ],
      ),
      child: mark,
    );
  }
}

class _DumbbellInfinityPainter extends CustomPainter {
  _DumbbellInfinityPainter({required this.body, required this.infinity});

  final Color body;
  final Color infinity;

  @override
  void paint(Canvas canvas, Size size) {
    // 100 x 100 기준 좌표 (앱 아이콘 SVG 와 같음)
    final s = size.width / 100;
    canvas.save();
    canvas.scale(s);
    final fill = Paint()..color = body;
    RRect r(double x, double y, double w, double h, double rad) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(rad));
    canvas.drawRRect(r(13, 31, 12, 38, 4), fill);
    canvas.drawRRect(r(25, 37, 7, 26, 3), fill);
    canvas.drawRRect(r(75, 31, 12, 38, 4), fill);
    canvas.drawRRect(r(68, 37, 7, 26, 3), fill);
    final inf = Path()
      ..moveTo(50, 50)
      ..cubicTo(46, 43, 40, 40.5, 36, 43.5)
      ..cubicTo(32.5, 46.5, 32.5, 53.5, 36, 56.5)
      ..cubicTo(40, 59.5, 46, 57, 50, 50)
      ..cubicTo(54, 43, 60, 40.5, 64, 43.5)
      ..cubicTo(67.5, 46.5, 67.5, 53.5, 64, 56.5)
      ..cubicTo(60, 59.5, 54, 57, 50, 50)
      ..close();
    canvas.drawPath(
      inf,
      Paint()
        ..color = infinity
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DumbbellInfinityPainter old) =>
      old.body != body || old.infinity != infinity;
}
