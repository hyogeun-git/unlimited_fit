import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:video_player/video_player.dart';

import '../i18n/i18n.dart';
import '../models/video_analysis.dart';
import '../theme/app_colors.dart';

/// 영상 재생 위치(초)를 매 프레임 부드럽게 알려 줌
///  video_player 위치 값은 띄엄띄엄 와서, 마지막 값 + 흐른 시간으로 추정
class PlaybackBuilder extends StatefulWidget {
  const PlaybackBuilder({super.key, required this.controller, required this.builder});

  final VideoPlayerController controller;
  final Widget Function(BuildContext context, double sec) builder;

  @override
  State<PlaybackBuilder> createState() => _PlaybackBuilderState();
}

class _PlaybackBuilderState extends State<PlaybackBuilder> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) {
    if (widget.controller.value.isPlaying || _dirty) {
      _dirty = false;
      setState(() {});
    }
  });
  Duration _basePos = Duration.zero;
  DateTime _baseWall = DateTime.now();
  bool _dirty = true;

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
    _dirty = true;
  }

  @override
  void didUpdateWidget(PlaybackBuilder old) {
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
    var s = _basePos.inMicroseconds / 1e6;
    if (v.isPlaying) {
      s += DateTime.now().difference(_baseWall).inMicroseconds / 1e6 * v.playbackSpeed;
    }
    final dur = v.duration.inMicroseconds / 1e6;
    return dur > 0 ? s.clamp(0, dur).toDouble() : s;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _sec);
}

/// 바 속도 그래프: 시간에 따른 위아래 속도 + 렙 구간 + 지금 위치. 누르면 그 시간으로 이동
class VelocityChart extends StatelessWidget {
  const VelocityChart(
      {super.key, required this.data, required this.sec, this.onSeek, this.height = 84, this.onVideo = false});

  final bool onVideo; // 영상 위에 겹쳐 그릴 때 (어두운 배경용 색)
  final AnalysisData data;
  final double sec;
  final ValueChanged<double>? onSeek;
  final double height;

  @override
  Widget build(BuildContext context) {
    final dur = data.frames.isEmpty ? 1.0 : math.max(data.frames.last.t, 0.1);
    return LayoutBuilder(builder: (context, box) {
      void seek(Offset p) => onSeek?.call((p.dx / box.maxWidth).clamp(0.0, 1.0) * dur);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => seek(d.localPosition),
        onHorizontalDragUpdate: (d) => seek(d.localPosition),
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(
            painter: _VelocityPainter(
              data: data,
              sec: sec,
              dur: dur,
              neon: onVideo ? const Color(0xFF5AB8F0) : AppColors.neon,
              muted: onVideo ? Colors.white70 : AppColors.textMuted,
              label: tr('{0}렙'),
              setupLabel: tr('준비'),
            ),
          ),
        ),
      );
    });
  }
}

class _VelocityPainter extends CustomPainter {
  _VelocityPainter({
    required this.data,
    required this.sec,
    required this.dur,
    required this.neon,
    required this.muted,
    required this.label,
    required this.setupLabel,
  });

  final AnalysisData data;
  final double sec, dur;
  final Color neon, muted;
  final String label, setupLabel;

  @override
  void paint(Canvas canvas, Size size) {
    final sp = data.speeds;
    var hi = data.isRel ? 0.02 : 0.3, lo = -hi;
    for (final v in sp) {
      if (v == null) continue;
      hi = math.max(hi, v);
      lo = math.min(lo, v);
    }
    hi *= 1.1;
    lo *= 1.1;
    const top = 14.0, bottom = 4.0;
    final h = size.height - top - bottom;
    double x(double t) => t / dur * size.width;
    double y(double v) => top + (hi - v) / (hi - lo) * h;

    // 렙에서 뺀 준비 동작 (덤벨 들기·자세 잡기): 회색
    for (final st in data.setup) {
      final rect = Rect.fromLTRB(x(st.$1), top, x(st.$2), top + h);
      canvas.drawRect(rect, Paint()..color = muted.withValues(alpha: 0.12));
      final tp = TextPainter(
        text: TextSpan(text: setupLabel, style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w700)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(rect.center.dx - tp.width / 2, 0));
    }
    // 렙 구간 (올라가는 구간)
    for (final r in data.reps) {
      final rect = Rect.fromLTRB(x(r.t0), top, x(r.t1), top + h);
      canvas.drawRect(rect, Paint()..color = neon.withValues(alpha: 0.10));
      final tp = TextPainter(
        text: TextSpan(
            text: label.replaceAll('{0}', '${r.n}'),
            style: TextStyle(color: neon, fontSize: 9, fontWeight: FontWeight.w800)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(rect.center.dx - tp.width / 2, 0));
    }
    // 0 기준선
    canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)),
        Paint()
          ..color = muted.withValues(alpha: 0.4)
          ..strokeWidth = 1);
    // 속도 선: 올라갈 때(+) 밝게, 내려갈 때(-) 흐리게
    Offset? prev;
    double? prevV;
    for (var i = 0; i < sp.length; i++) {
      final v = sp[i];
      if (v == null) {
        prev = null;
        continue;
      }
      final p = Offset(x(data.frames[i].t), y(v));
      if (prev != null && prevV != null) {
        final up = v + prevV > 0;
        canvas.drawLine(
            prev,
            p,
            Paint()
              ..color = up ? neon : muted.withValues(alpha: 0.7)
              ..strokeWidth = up ? 2 : 1.4
              ..strokeCap = StrokeCap.round);
      }
      prev = p;
      prevV = v;
    }
    // 지금 위치
    final cx = x(sec.clamp(0.0, dur).toDouble());
    canvas.drawLine(Offset(cx, top - 2), Offset(cx, top + h),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.85)
          ..strokeWidth = 1.5);
    final i = data.indexAt(sec);
    final v = data.speedAt(i);
    if (v != null) canvas.drawCircle(Offset(cx, y(v)), 3.5, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_VelocityPainter old) => old.sec != sec || old.data != data || old.neon != neon;
}

/// 렙별 평균 속도 막대: 지금 렙 강조, 첫 렙 대비 -20% 기준선
class RepBars extends StatelessWidget {
  const RepBars(
      {super.key, required this.reps, this.current, this.height = 64, this.lossLimit = 20, this.onVideo = false});

  final bool onVideo;
  final List<AnalysisRep> reps;
  final AnalysisRep? current;
  final double height;
  final double lossLimit; // 세트 종료 기준 속도 감소 %

  @override
  Widget build(BuildContext context) {
    if (reps.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _RepBarsPainter(
          reps: reps,
          current: current?.n,
          neon: onVideo ? const Color(0xFF5AB8F0) : AppColors.neon,
          muted: onVideo ? Colors.white70 : AppColors.textMuted,
          warn: onVideo ? const Color(0xFFFFB74D) : AppColors.warn,
          lossLimit: lossLimit,
        ),
      ),
    );
  }
}

class _RepBarsPainter extends CustomPainter {
  _RepBarsPainter({
    required this.reps,
    required this.current,
    required this.neon,
    required this.muted,
    required this.warn,
    required this.lossLimit,
  });

  final List<AnalysisRep> reps;
  final int? current;
  final Color neon, muted, warn;
  final double lossLimit;

  @override
  void paint(Canvas canvas, Size size) {
    final maxV = reps.map((r) => r.mcv).reduce(math.max) * 1.15;
    const top = 12.0, bottom = 12.0;
    final h = size.height - top - bottom;
    final slot = size.width / math.max(reps.length, 6);
    final bw = slot * 0.6;
    final topV = reps.map((r) => r.mcv).reduce(math.max);
    final limit = topV * (1 - lossLimit / 100); // 가장 빠른 렙 대비 -20%
    for (var i = 0; i < reps.length; i++) {
      final r = reps[i];
      final bh = r.mcv / maxV * h;
      final left = i * slot + (slot - bw) / 2;
      final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top + h - bh, bw, bh), const Radius.circular(3));
      final isCur = r.n == current;
      final under = r.mcv <= limit;
      final c = under ? warn : neon;
      canvas.drawRRect(rect, Paint()..color = c.withValues(alpha: isCur ? 1 : 0.45));
      final best = reps.map((x) => x.mcv).reduce(math.max);
      _text(canvas, r.rel ? '${(r.mcv / best * 100).round()}%' : r.mcv.toStringAsFixed(2),
          Offset(left + bw / 2, top + h - bh - 11),
          isCur ? Colors.white : muted, 9);
      _text(canvas, '${r.n}', Offset(left + bw / 2, top + h + 1), muted, 9);
    }
    // -20% 기준선 (렙이 2개 이상일 때)
    if (reps.length >= 2) {
      final ly = top + h - limit / maxV * h;
      final paint = Paint()
        ..color = warn.withValues(alpha: 0.8)
        ..strokeWidth = 1;
      for (var x = 0.0; x < size.width; x += 6) {
        canvas.drawLine(Offset(x, ly), Offset(math.min(x + 3, size.width), ly), paint);
      }
      _text(canvas, '-${lossLimit.round()}%', Offset(size.width - 14, ly - 11), warn, 9);
    }
  }

  void _text(Canvas canvas, String t, Offset center, Color color, double size) {
    final tp = TextPainter(
      text: TextSpan(text: t, style: TextStyle(color: color, fontSize: size, fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy));
  }

  @override
  bool shouldRepaint(_RepBarsPainter old) => old.current != current || old.reps != reps || old.neon != neon;
}
