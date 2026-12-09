import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/program.dart' show fmtMonthDay, fmtNum;
import '../theme/app_colors.dart';
import '../i18n/i18n.dart';
import '../services/units.dart';

/// 날짜별 값 한 점
class ChartPoint {
  const ChartPoint(this.date, this.value);
  final DateTime date;
  final double value;
}

/// 간단한 꺾은선 그래프 (추가 패키지 없이 직접 그림)
class SimpleLineChart extends StatelessWidget {
  const SimpleLineChart({
    super.key,
    required this.points,
    this.unit = 'kg',
    this.height = 170,
    Color? color,
    this.emptyText = '기록이 2개 이상이면 그래프가 보여요.', // i18n-ignore
  }) : _color = color;

  final List<ChartPoint> points; // 날짜 오름차순
  final String unit;
  final double height;
  final Color? _color;

  /// 선 색 (안 정하면 포인트 색)
  Color get color => _color ?? AppColors.neon;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    // kg 그래프는 lb 설정이면 lb로 바꿔 그림
    final toLb = this.unit == 'kg' && Units.isLb;
    final points = toLb
        ? [for (final p in this.points) ChartPoint(p.date, Units.dispBody(p.value)!)]
        : this.points;
    final unit = toLb ? 'lb' : this.unit;
    if (points.length < 2) {
      return SizedBox(
        height: 60,
        child: Center(
          child: Text(tr(emptyText),
              style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
        ),
      );
    }
    final first = points.first.value, last = points.last.value;
    final diff = last - first;
    final sign = diff > 0 ? '+' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('${fmtNum(last)}$unit',
                style: TextStyle(
                    fontSize: 22, fontWeight: FontWeight.w900, color: color)),
            const SizedBox(width: 8),
            Text('$sign${fmtNum((diff * 10).round() / 10)}$unit',
                style: TextStyle(
                    color: diff == 0
                        ? AppColors.textMuted
                        : diff > 0
                            ? AppColors.warn
                            : AppColors.neonSoft,
                    fontWeight: FontWeight.w700)),
            const Spacer(),
            Text(
                '${fmtMonthDay(points.first.date)} ~ ${fmtMonthDay(points.last.date)}',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: height,
          child: CustomPaint(
            painter: _LinePainter(points, color),
            size: Size.infinite,
          ),
        ),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.points, this.color);

  final List<ChartPoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 40.0, bottom = 18.0, top = 6.0, right = 8.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;

    var minV = points.map((p) => p.value).reduce(math.min);
    var maxV = points.map((p) => p.value).reduce(math.max);
    if (maxV - minV < 1) {
      minV -= 0.5;
      maxV += 0.5;
    }
    final pad = (maxV - minV) * 0.1;
    minV -= pad;
    maxV += pad;

    final t0 = points.first.date.millisecondsSinceEpoch.toDouble();
    final t1 = points.last.date.millisecondsSinceEpoch.toDouble();
    final span = math.max(t1 - t0, 1.0);

    Offset at(ChartPoint p) => Offset(
          left + (p.date.millisecondsSinceEpoch - t0) / span * w,
          top + (1 - (p.value - minV) / (maxV - minV)) * h,
        );

    // 가로 눈금 3개
    final grid = Paint()
      ..color = AppColors.textMuted.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = top + h * i / 2;
      canvas.drawLine(Offset(left, y), Offset(left + w, y), grid);
      final v = maxV - (maxV - minV) * i / 2;
      final tp = TextPainter(
        text: TextSpan(
            text: fmtNum((v * 10).round() / 10),
            style: TextStyle(color: AppColors.textMuted, fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(left - tp.width - 6, y - tp.height / 2));
    }

    // 아래 날짜 (처음 · 끝)
    for (final p in [points.first, points.last]) {
      final tp = TextPainter(
        text: TextSpan(
            text: fmtMonthDay(p.date),
            style: TextStyle(color: AppColors.textMuted, fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = at(p).dx;
      final maxX = math.max(left, left + w - tp.width);
      final dx = math.min(math.max(x - tp.width / 2, left), maxX);
      tp.paint(canvas, Offset(dx, top + h + 4));
    }

    // 아래 채우기 + 선
    final path = Path();
    final fill = Path();
    for (var i = 0; i < points.length; i++) {
      final o = at(points[i]);
      if (i == 0) {
        path.moveTo(o.dx, o.dy);
        fill.moveTo(o.dx, top + h);
        fill.lineTo(o.dx, o.dy);
      } else {
        path.lineTo(o.dx, o.dy);
        fill.lineTo(o.dx, o.dy);
      }
    }
    fill.lineTo(at(points.last).dx, top + h);
    fill.close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0.0)],
          ).createShader(Rect.fromLTWH(left, top, w, h)));
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round);

    // 점
    final dot = Paint()..color = color;
    final hole = Paint()..color = AppColors.surface;
    for (final p in points) {
      final o = at(p);
      canvas.drawCircle(o, 3.5, dot);
      canvas.drawCircle(o, 1.5, hole);
    }
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) =>
      old.points != points || old.color != color;
}
