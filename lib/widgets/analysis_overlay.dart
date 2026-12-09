import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:video_player/video_player.dart';

import '../i18n/i18n.dart';
import '../models/analysis_labels.dart';
import '../models/video_analysis.dart';
import '../theme/app_colors.dart';

/// 영상 위에 관절 스켈레톤 + 바 경로를 겹쳐 그림 (재생 위치에 맞춰 매 프레임)
///  video_player 의 위치 값은 띄엄띄엄 와서, 마지막 값 + 흐른 시간으로 부드럽게 추정
class AnalysisOverlay extends StatefulWidget {
  const AnalysisOverlay({
    super.key,
    required this.controller,
    required this.data,
    this.showSkeleton = true,
    this.showBar = true,
    this.showAngles = false,
    this.showBadge = true,
    this.joints = 'full',
  });

  final String joints; // 보여 줄 관절: arms 팔 / legs 다리 / full 전신
  final bool showBadge; // 왼쪽 위 속도 배지 (세트 카드가 있으면 끔)
  final VideoPlayerController controller;
  final AnalysisData data;
  final bool showSkeleton;
  final bool showBar;
  final bool showAngles;

  @override
  State<AnalysisOverlay> createState() => _AnalysisOverlayState();
}

class _AnalysisOverlayState extends State<AnalysisOverlay> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));
  Duration _basePos = Duration.zero;
  DateTime _baseWall = DateTime.now();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onVideo);
    _onVideo();
    _ticker.start();
  }

  void _onVideo() {
    _basePos = widget.controller.value.position;
    _baseWall = DateTime.now();
  }

  @override
  void didUpdateWidget(AnalysisOverlay old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onVideo);
      widget.controller.addListener(_onVideo);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onVideo);
    _ticker.dispose();
    super.dispose();
  }

  double get _sec {
    final v = widget.controller.value;
    var ms = _basePos.inMicroseconds / 1e6;
    if (v.isPlaying) {
      ms += DateTime.now().difference(_baseWall).inMicroseconds / 1e6 * v.playbackSpeed;
    }
    final dur = v.duration.inMicroseconds / 1e6;
    return dur > 0 ? ms.clamp(0, dur).toDouble() : ms;
  }

  @override
  Widget build(BuildContext context) {
    final sec = _sec;
    final d = widget.data;
    final i = d.indexAt(sec);
    final rep = d.repAt(sec);
    final speed = d.speedAt(i);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _OverlayPainter(
              data: d,
              index: i,
              rep: rep,
              showSkeleton: widget.showSkeleton,
              showBar: widget.showBar,
              showAngles: widget.showAngles,
              joints: widget.joints,
            ),
          ),
          if (widget.showBadge && widget.showBar && (rep != null || speed != null))
            Positioned(
              left: 8,
              top: 8,
              child: _SpeedBadge(rep: rep, speed: speed),
            ),
        ],
      ),
    );
  }
}

/// 왼쪽 위: 지금 렙 번호 + 속도
class _SpeedBadge extends StatelessWidget {
  const _SpeedBadge({this.rep, this.speed});
  final AnalysisRep? rep;
  final double? speed;

  @override
  Widget build(BuildContext context) {
    final s = speed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (rep != null)
              Text(tr('{0}렙 · 평균 {1} m/s', [rep!.n, rep!.mcv.toStringAsFixed(2)]),
                  style: const TextStyle(color: Color(0xFF5AB8F0))),
            if (s != null)
              Text(tr('지금 {0} m/s', [s.abs() < 0.05 ? '0.00' : s.toStringAsFixed(2)])),
          ],
        ),
      ),
    );
  }
}

class _OverlayPainter extends CustomPainter {
  _OverlayPainter({
    required this.data,
    required this.index,
    required this.rep,
    required this.showSkeleton,
    required this.showBar,
    this.showAngles = false,
    this.joints = 'full',
  });

  final String joints;
  final AnalysisData data;
  final int index;
  final AnalysisRep? rep;
  final bool showSkeleton;
  final bool showBar;
  final bool showAngles; // 대각선·정면 영상에서도 각도 보기 (참고용)

  static const _neon = Color(0xFF5AB8F0);
  static const _bone = Color(0xFF3DDC97);

  // COCO 관절 번호: 5,6 어깨 / 7,8 팔꿈치 / 9,10 손목 / 11,12 엉덩이 / 13,14 무릎 / 15,16 발목
  static const _links = [
    [5, 6], [5, 7], [7, 9], [6, 8], [8, 10],
    [5, 11], [6, 12], [11, 12], [11, 13], [13, 15], [12, 14], [14, 16],
  ];

  Offset _p(List<double> xy, Size s) => Offset(xy[0] * s.width, xy[1] * s.height);

  @override
  void paint(Canvas canvas, Size size) {
    final f = data.frames.isEmpty ? null : data.frames[index];
    if (f == null) return;
    if (showSkeleton && f.kp != null) {
      _skeleton(canvas, size, f.kp!, f);
      _badge(canvas, size);
    }
    if (showBar) _barPath(canvas, size);
    _breakdownMark(canvas, size);
  }

  void _skeleton(Canvas canvas, Size size, List<List<double>> kp, AnalysisFrame f) {
    final line = Paint()
      ..color = _bone.withValues(alpha: 0.9)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    // 가려져서 계산으로 채운 관절: 흐린 점선
    final guess = Paint()
      ..color = _bone.withValues(alpha: 0.5)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    bool ok(int j) => kp[j][2] >= 0.5;
    // 종목에 중요한 관절만: 팔 / 다리(+몸통) / 전신
    const arms = {5, 6, 7, 8, 9, 10}, legs = {5, 6, 11, 12, 13, 14, 15, 16};
    final scope = joints == 'arms' ? arms : joints == 'legs' ? legs : null;
    // 정면이 아니면 카메라 쪽(더 잘 보이는) 한쪽만 그려서 반대쪽 겹침 노이즈 없애기
    final front = data.accuracy == 'front';
    final leftScore = [5, 7, 9, 11, 13, 15].fold<double>(0, (a, j) => a + kp[j][2]);
    final rightScore = [6, 8, 10, 12, 14, 16].fold<double>(0, (a, j) => a + kp[j][2]);
    final leftSide = leftScore >= rightScore;
    bool keep(int j) {
      if (scope != null && !scope.contains(j)) return false;
      if (!front && j >= 5) return (j % 2 == 1) == leftSide;
      return true;
    }
    for (final l in _links) {
      if (!keep(l[0]) || !keep(l[1])) continue;
      if (!ok(l[0]) || !ok(l[1])) continue;
      final p0 = _p(kp[l[0]], size), p1 = _p(kp[l[1]], size);
      if (f.inferred(l[0]) || f.inferred(l[1])) {
        _dashed(canvas, p0, p1, guess);
      } else {
        canvas.drawLine(p0, p1, line);
      }
    }
    final dot = Paint()..color = Colors.white;
    final ring = Paint()
      ..color = Colors.white.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (var j = 5; j < kp.length; j++) {
      if (!ok(j) || !keep(j)) continue;
      canvas.drawCircle(_p(kp[j], size), 3.5, f.inferred(j) ? ring : dot);
    }
    // 각도는 옆모습 영상에서만 (대각선·정면은 2D 각도가 실제와 달라요)
    // 정확도: 측면 → 관절 각도 / 정면 → 좌우 대칭 / 그 외 → 참고용 표시
    final ref = data.accuracy == 'ref' ? ' ${tr('(참고)')}' : '';
    if (data.accuracy == 'front') {
      _frontal(canvas, size, kp);
      return;
    }
    final raw = data.exercise ?? (data.lying ? 'bench' : 'other');
    // 보여 주는 관절 범위에 맞는 각도만: 팔 → 팔꿈치 / 다리 → 무릎·엉덩이 / 전신 → 종목별
    final ex = joints == 'arms'
        ? 'bench'
        : joints == 'legs'
            ? (raw == 'deadlift' ? 'deadlift' : raw == 'squat' ? 'squat' : 'other')
            : (const {'db_bench', 'db_press', 'db_row', 'db_curl', 'pullup', 'pullup_w', 'dip', 'dip_w',
                    'dumbbell', 'bodyweight'}.contains(raw)
                ? 'bench'
                : raw);
    // 카메라 쪽(더 잘 보이는) 팔·다리
    final armL = kp[5][2] + kp[7][2] + kp[9][2], armR = kp[6][2] + kp[8][2] + kp[10][2];
    final legL = kp[11][2] + kp[13][2] + kp[15][2], legR = kp[12][2] + kp[14][2] + kp[16][2];
    final arm = armL >= armR ? [5, 7, 9] : [6, 8, 10];
    final leg = legL >= legR ? [5, 11, 13, 15] : [6, 12, 14, 16];
    final sh = kp[leg[0]], hip = kp[leg[1]], knee = kp[leg[2]], ank = kp[leg[3]];

    if (ex == 'bench') {
      if (ok(arm[0]) && ok(arm[1]) && ok(arm[2])) {
        _angle(canvas, size, kp[arm[0]], kp[arm[1]], kp[arm[2]], tr('팔꿈치') + ref);
      }
      return;
    }
    if (ex != 'deadlift' && ok(leg[1]) && ok(leg[2]) && ok(leg[3])) {
      _angle(canvas, size, hip, knee, ank, tr('무릎') + ref);
    }
    if (ok(leg[0]) && ok(leg[1]) && ok(leg[2])) {
      _angle(canvas, size, sh, hip, knee, tr('엉덩이') + ref);
    }
    if (ex == 'deadlift' && ok(leg[0]) && ok(leg[1])) {
      // 등 기울기: 어깨-엉덩이 선이 바닥과 이루는 각 (0° = 수평, 90° = 똑바로 섬)
      final w = data.width.toDouble(), h = data.height.toDouble();
      final dx = ((sh[0] - hip[0]) * w).abs(), dy = (hip[1] - sh[1]) * h;
      final deg = math.atan2(dy, dx) * 180 / math.pi;
      _label(canvas, (_p(sh, size) + _p(hip, size)) / 2 + const Offset(-60, -8),
          tr('등 {0}°', [deg.round()]) + ref);
    }
    if (ex == 'squat' && ok(leg[1]) && ok(leg[2])) {
      // 깊이: 엉덩이 관절이 무릎보다 아래면 패럴렐 아래
      final below = hip[1] > knee[1];
      _label(canvas, _p(knee, size) + const Offset(10, 12),
          below ? tr('✓ 패럴렐 아래') : tr('패럴렐 위'),
          color: below ? const Color(0xFF3DDC97) : Colors.white);
    }
  }

  /// 정면 영상: 무릎이 안쪽으로 모이는 정도 + 어깨·골반 기울기 (좌우 대칭)
  void _frontal(Canvas canvas, Size size, List<List<double>> kp) {
    bool ok(int j) => kp[j][2] >= 0.5;
    final w = data.width.toDouble(), h = data.height.toDouble();
    Offset px(List<double> k) => Offset(k[0] * w, k[1] * h); // 실제 비율 좌표
    // 몸 가운데 (양쪽 엉덩이 가운데)
    final mid = ok(11) && ok(12)
        ? (px(kp[11]) + px(kp[12])) / 2
        : ok(5) && ok(6)
            ? (px(kp[5]) + px(kp[6])) / 2
            : Offset(w / 2, h / 2);
    final showLegs = joints != 'arms', showArms = joints != 'legs';
    for (final leg in const [[11, 13, 15], [12, 14, 16]]) {
      if (!showLegs) break;
      if (!ok(leg[0]) || !ok(leg[1]) || !ok(leg[2])) continue;
      final hp = px(kp[leg[0]]), kn = px(kp[leg[1]]), an = px(kp[leg[2]]);
      final v1 = hp - kn, v2 = an - kn;
      final cos = (v1.dx * v2.dx + v1.dy * v2.dy) / (v1.distance * v2.distance + 1e-6);
      final bend = 180 - math.acos(cos.clamp(-1.0, 1.0)) * 180 / math.pi;
      // 엉덩이-발목 선보다 무릎이 몸 가운데 쪽이면 안쪽으로 모임
      final tt = ((kn - hp).dx * (an - hp).dx + (kn - hp).dy * (an - hp).dy) / ((an - hp).distanceSquared + 1e-6);
      final onLine = hp + (an - hp) * tt.clamp(0.0, 1.0);
      final inward = (kn.dx - onLine.dx).sign == (mid.dx - onLine.dx).sign;
      // 무릎이 많이 굽은 자세(앉아 있음·깊은 스쿼트)에서는 정면 2D 값이 의미가 없어서 안 보여 줌
      if (bend < 3 || bend > 40) continue;
      _label(canvas, _p(kp[leg[1]], size) + const Offset(8, -6),
          inward ? tr('무릎 안쪽 {0}°', [bend.round()]) : tr('무릎 바깥 {0}°', [bend.round()]),
          color: inward && bend >= 10 ? const Color(0xFFFFB74D) : Colors.white);
    }
    // 어깨·골반·양손 높이 기울기 (보여 주는 관절 범위에 맞춰)
    for (final pr in [
      if (showArms) [5, 6, tr('어깨')],
      if (showArms) [9, 10, tr('양손')],
      if (showLegs) [11, 12, tr('골반')],
    ]) {
      final a = pr[0] as int, b = pr[1] as int;
      if (!ok(a) || !ok(b)) continue;
      final pa = px(kp[a]), pb = px(kp[b]);
      final deg = math.atan2((pb.dy - pa.dy).abs(), (pb.dx - pa.dx).abs()) * 180 / math.pi;
      final at = (_p(kp[a], size) + _p(kp[b], size)) / 2 + const Offset(-30, -22);
      _label(canvas, at, tr('{0} 기울기 {1}°', [pr[2], deg.toStringAsFixed(0)]),
          color: deg >= 5 ? const Color(0xFFFFB74D) : Colors.white);
    }
  }

  /// 오른쪽 위: 정확도 표시
  void _badge(Canvas canvas, Size size) {
    final good = data.accuracy != 'ref';
    final tp = TextPainter(
      text: TextSpan(
          text: accuracyLabel(data.accuracy),
          style: TextStyle(
              color: good ? const Color(0xFF3DDC97) : const Color(0xFFFFB74D),
              fontSize: 10,
              fontWeight: FontWeight.w800)),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width * 0.6);
    final at = Offset(size.width - tp.width - 14, 10);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(at.dx - 6, at.dy - 3, tp.width + 12, tp.height + 6), const Radius.circular(8)),
        Paint()..color = const Color(0xFF1E2128).withValues(alpha: 0.82));
    tp.paint(canvas, at);
  }

  /// 동작이 가장 크게 무너진 순간: 빨간 링 + 설명 (그 시점 앞뒤 0.7초)
  void _breakdownMark(Canvas canvas, Size size) {
    final b = data.breakdown;
    if (b == null || data.frames.isEmpty) return;
    final now = data.frames[index].t;
    final dt = (now - b.t).abs();
    if (dt > 0.7) return;
    final i = data.indexAt(b.t);
    final at = data.frames[i].bar ?? data.frames[index].bar;
    if (at == null) return;
    final c = _p(at, size);
    final pulse = 0.5 + 0.5 * math.cos(now * 12);
    final red = const Color(0xFFFF5A5F);
    canvas.drawCircle(
        c,
        22 + 6 * pulse,
        Paint()
          ..color = red.withValues(alpha: 0.5 + 0.4 * pulse)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
    final txt = b.metric == 'bar'
        ? tr('⚠ 무너짐 · {0} {1}{2}', [metricLabel('bar'), b.delta.abs().toStringAsFixed(1), b.unit == '%' ? '%' : 'cm'])
        : tr('⚠ 무너짐 · {0} {1}°', [metricLabel(b.metric), b.delta.toStringAsFixed(0)]);
    _label(canvas, c + const Offset(26, -10), txt, color: red);
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Paint paint) {
    final d = b - a;
    final len = d.distance;
    if (len < 1) return;
    final u = d / len;
    for (var t = 0.0; t < len; t += 9) {
      canvas.drawLine(a + u * t, a + u * math.min(t + 5, len), paint);
    }
  }

  void _label(Canvas canvas, Offset at, String text, {Color color = Colors.white}) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800)),
      textDirection: TextDirection.ltr,
    )..layout();
    final bg = RRect.fromRectAndRadius(
        Rect.fromLTWH(at.dx - 4, at.dy - 2, tp.width + 8, tp.height + 4), const Radius.circular(6));
    canvas.drawRRect(bg, Paint()..color = Colors.black.withValues(alpha: 0.55));
    tp.paint(canvas, at);
  }

  /// b 를 꼭짓점으로 한 각도 (실제 화면 비율로 계산)
  void _angle(Canvas canvas, Size size, List<double> a, List<double> b, List<double> c, String label) {
    final w = data.width.toDouble(), h = data.height.toDouble();
    final v1 = Offset((a[0] - b[0]) * w, (a[1] - b[1]) * h);
    final v2 = Offset((c[0] - b[0]) * w, (c[1] - b[1]) * h);
    final cos = (v1.dx * v2.dx + v1.dy * v2.dy) / (v1.distance * v2.distance + 1e-6);
    final deg = math.acos(cos.clamp(-1.0, 1.0)) * 180 / math.pi;
    final tp = TextPainter(
      text: TextSpan(
        text: '$label ${deg.round()}°',
        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final at = _p(b, size) + const Offset(10, -8);
    final bg = RRect.fromRectAndRadius(
        Rect.fromLTWH(at.dx - 4, at.dy - 2, tp.width + 8, tp.height + 4), const Radius.circular(6));
    canvas.drawRRect(bg, Paint()..color = Colors.black.withValues(alpha: 0.55));
    tp.paint(canvas, at);
  }

  void _barPath(Canvas canvas, Size size) {
    // 1) 영상 전체 바 경로 (흐리게)
    final all = Path();
    var started = false;
    for (final f in data.frames) {
      final b = f.bar;
      if (b == null) {
        started = false;
        continue;
      }
      final o = _p(b, size);
      if (!started) {
        all.moveTo(o.dx, o.dy);
        started = true;
      } else {
        all.lineTo(o.dx, o.dy);
      }
    }
    canvas.drawPath(
      all,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    // 2) 최근 1.5초 궤적 (속도가 빠를수록 밝은 하늘색)
    final from = (index - (data.fps * 1.5).round()).clamp(0, data.frames.length - 1);
    for (var i = from + 1; i <= index; i++) {
      final a = data.frames[i - 1].bar, b = data.frames[i].bar;
      if (a == null || b == null) continue;
      // 밝기: m/s 면 1.2 m/s 기준, 상대 모드면 가장 빠른 렙의 2배 기준
      final top = data.isRel ? math.max(data.bestMcv * 2, 1e-6) : 1.2;
      final sp = (data.speedAt(i) ?? 0).abs().clamp(0.0, top) / top;
      final fade = (i - from) / (index - from + 1);
      final paint = Paint()
        ..color = Color.lerp(const Color(0xFF2B6C99), _neon, sp)!.withValues(alpha: 0.35 + 0.65 * fade)
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round;
      // 원판을 놓쳐 손목으로 메운 구간은 점선 (추정)
      if (data.frames[i].filled || data.frames[i - 1].filled) {
        _dashed(canvas, _p(a, size), _p(b, size), paint..strokeWidth = 3);
      } else {
        canvas.drawLine(_p(a, size), _p(b, size), paint);
      }
    }
    // 3) 지금 바 위치 (원판 크기 링 + 가운데 점)
    final cur = data.frames[index].bar;
    if (cur != null) {
      final c = _p(cur, size);
      final r = (data.plateR ?? 0.05) * math.max(size.width, size.height);
      final est = data.frames[index].filled; // 손목으로 메운 위치: 흐린 링 + "추정"
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..color = _neon.withValues(alpha: est ? 0.4 : 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
      canvas.drawCircle(c, 4, Paint()..color = _neon.withValues(alpha: est ? 0.5 : 1));
      if (est) _label(canvas, c + Offset(r + 4, -8), tr('추정 (손목)'), color: const Color(0xFF8FD3FF));
    }
  }

  @override
  bool shouldRepaint(_OverlayPainter old) =>
      old.index != index ||
      old.showBar != showBar ||
      old.showSkeleton != showSkeleton ||
      old.showAngles != showAngles ||
      old.joints != joints ||
      old.data != data;
}

/// 렙별 속도 표 (영상 상세 화면)
class RepTable extends StatelessWidget {
  const RepTable({super.key, required this.reps, this.onTapRep, this.breakdownRep});

  final List<AnalysisRep> reps;
  final int? breakdownRep; // 가장 크게 무너진 렙 (강조)

  /// "바 +2.1cm" / "무릎 −9°"
  static String _devText(Breakdown w) {
    final short = switch (w.metric) {
      'bar' => tr('바'),
      'knee' => tr('무릎'),
      'hip' => tr('엉덩이'),
      'elbow' => tr('팔꿈치'),
      'back' => tr('등'),
      _ => w.metric,
    };
    final sign = w.delta >= 0 ? '+' : '−';
    final unit = w.unit == 'deg' ? '°' : (w.unit == '%' ? '%' : 'cm');
    return '$short $sign${w.delta.abs().toStringAsFixed(w.unit == 'deg' ? 0 : 1)}$unit';
  }
  final void Function(AnalysisRep rep)? onTapRep;

  @override
  Widget build(BuildContext context) {
    TextStyle head = TextStyle(color: AppColors.textMuted, fontSize: 11, fontWeight: FontWeight.w700);
    Widget cell(String t, {TextStyle? style, TextAlign align = TextAlign.right}) =>
        Expanded(child: Text(t, textAlign: align, style: style ?? const TextStyle(fontSize: 13)));
    final rel = reps.any((r) => r.rel);
    final hasDev = reps.any((r) => r.worst != null);
    final best = reps.isEmpty ? 0.0 : reps.map((r) => r.mcv).reduce(math.max);
    return Column(
      children: [
        Row(children: [
          cell(tr('렙'), style: head, align: TextAlign.left),
          cell(tr('평균 m/s'), style: head),
          cell(rel ? tr('최고 %') : tr('최고 m/s'), style: head),
          cell(rel ? tr('거리') : tr('거리 cm'), style: head),
          cell(rel ? tr('흔들림 %') : tr('흔들림 cm'), style: head),
          if (hasDev) cell(tr('평균과 차이'), style: head),
        ]),
        const SizedBox(height: 4),
        for (final r in reps)
          InkWell(
            onTap: onTapRep == null ? null : () => onTapRep!(r),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                cell('${r.n}', align: TextAlign.left, style: const TextStyle(fontWeight: FontWeight.w800)),
                cell(rel ? '${(r.mcv / best * 100).round()}%' : r.mcv.toStringAsFixed(2),
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: r.mcv == best ? AppColors.neon : null)),
                cell(rel ? '${(r.pcv / best * 100).round()}%' : r.pcv.toStringAsFixed(2)),
                cell(rel ? '-' : (r.rom * 100).toStringAsFixed(0)),
                cell(r.devCm.toStringAsFixed(1),
                    style: TextStyle(fontSize: 13, color: r.devCm >= (rel ? 10 : 5) ? AppColors.warn : null)),
                if (hasDev)
                  cell(
                    r.worst == null
                        ? '-'
                        : '${r.n == breakdownRep ? '⚠ ' : ''}${_devText(r.worst!)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: r.n == breakdownRep ? FontWeight.w800 : FontWeight.w500,
                      color: r.n == breakdownRep ? AppColors.warn : null,
                    ),
                  ),
              ]),
            ),
          ),
      ],
    );
  }
}
