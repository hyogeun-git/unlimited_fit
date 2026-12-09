import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../models/video_analysis.dart';
import '../services/units.dart';

/// 영상 속 세트 정보: 종목 · 세트 · 목표(무게×횟수) · 실제 기록 · 지금 렙 · 바 속도
class SetHudInfo {
  const SetHudInfo({
    required this.exercise,
    this.setNo,
    this.plannedSets,
    this.targetReps = '',
    this.targetKg,
    this.targetPct,
    this.targetRpe,
    this.actualKg,
    this.actualReps,
    this.actualRpe,
  });

  final String exercise;
  final int? setNo;
  final int? plannedSets;
  final String targetReps; // "5", "8-10"
  final double? targetKg;
  final double? targetPct; // 1RM 대비 % (무게 대신 처방했을 때)
  final double? targetRpe;
  final double? actualKg;
  final int? actualReps;
  final double? actualRpe;

  /// 목표 횟수 범위 (8-10 → 8~10, 5 → 5~5)
  (int, int)? get repRange {
    final m = RegExp(r'(\d+)(?:\s*[-~]\s*(\d+))?').firstMatch(targetReps);
    if (m == null) return null;
    final a = int.parse(m.group(1)!);
    final b = m.group(2) == null ? a : int.parse(m.group(2)!);
    return (math.min(a, b), math.max(a, b));
  }

  /// 렙 점으로 보여 줄 목표 횟수 (범위면 큰 쪽)
  int? get targetCount => repRange?.$2;

  bool get weightChanged => actualKg != null && targetKg != null && (actualKg! - targetKg!).abs() > 0.01;

  bool get repsChanged {
    final r = repRange, a = actualReps;
    if (r == null || a == null) return false;
    return a < r.$1 || a > r.$2;
  }

  bool get changed => weightChanged || repsChanged;
  bool get hasActual => actualKg != null || actualReps != null;
}

/// 영상 왼쪽 위 세트 카드 (앱 카드와 같은 모양: 어두운 면 + 하늘색 포인트)
class SetHud extends StatelessWidget {
  const SetHud({super.key, required this.info, required this.data, required this.sec, this.scale = 1});

  final SetHudInfo? info;
  final AnalysisData data;
  final double sec;
  final double scale;

  static const neon = Color(0xFF5AB8F0);
  static const ok = Color(0xFF3DDC97);
  static const warn = Color(0xFFFFB74D);
  static const surface = Color(0xFF1E2128);
  static const muted = Color(0xFF8A96A3);

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final i = info;
    // 지금까지 끝난 렙 / 진행 중인 렙
    var done = 0;
    AnalysisRep? cur;
    for (final r in data.reps) {
      if (sec >= r.t1) done++;
      if (sec >= r.t0 && sec < r.t1) cur = r;
    }
    final last = done > 0 ? data.reps[done - 1] : null;
    final speed = data.speedAt(data.indexAt(sec));
    // 속도 감소: 지금까지 렙 중 가장 빠른 렙 대비 (첫 렙이 덜 된 렙이어도 음수 안 나오게)
    final soFar = data.reps.take(done);
    final top = soFar.isEmpty ? null : soFar.map((r) => r.mcv).reduce(math.max);
    final loss = (last != null && top != null && top > 0 && done >= 2)
        ? math.max(0.0, (top - last.mcv) / top * 100)
        : null;
    final target = i?.targetCount;

    TextStyle t(double size, {Color color = Colors.white, FontWeight w = FontWeight.w700, double? h}) =>
        TextStyle(color: color, fontSize: size * s, fontWeight: w, height: h, letterSpacing: -0.2);

    // 목표 처방 글자: "140kg × 5" / "80% × 5"
    String presc(double? kg, double? pct, String reps) => [
          if (kg != null) fmtW(kg) else if (pct != null) '${_n(pct)}%',
          if (reps.trim().isNotEmpty) reps.trim(),
        ].join(' × ');

    return Container(
      constraints: BoxConstraints(maxWidth: 230 * s),
      decoration: BoxDecoration(
        color: surface.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(14 * s),
        border: Border.all(color: neon.withValues(alpha: 0.28)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 10 * s)],
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 왼쪽 포인트 막대 (실제가 목표와 다르면 주황)
            Container(
              width: 4 * s,
              decoration: BoxDecoration(
                color: (i?.changed ?? false) ? warn : neon,
                borderRadius: BorderRadius.horizontal(left: Radius.circular(14 * s)),
              ),
            ),
            Flexible(
              child: Padding(
                padding: EdgeInsets.fromLTRB(10 * s, 8 * s, 12 * s, 9 * s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (i != null) ...[
                      // 종목 · 세트
                      Text(
                        [
                          i.exercise.toUpperCase(),
                          if (i.setNo != null)
                            i.plannedSets != null
                                ? tr('{0}/{1}세트', [i.setNo, i.plannedSets])
                                : tr('{0}세트', [i.setNo]),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t(10, color: muted, w: FontWeight.w800),
                      ),
                      SizedBox(height: 3 * s),
                      // 목표 → 실제
                      if (i.changed) ...[
                        Text(
                          tr('목표 {0}', [presc(i.targetKg, i.targetPct, i.targetReps)]),
                          style: t(11, color: muted, w: FontWeight.w600).copyWith(
                            decoration: TextDecoration.lineThrough,
                            decorationColor: muted,
                          ),
                        ),
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(
                            child: Text(
                              presc(i.actualKg ?? i.targetKg, null,
                                  i.actualReps?.toString() ?? i.targetReps),
                              style: t(19, color: warn, w: FontWeight.w900, h: 1.1),
                            ),
                          ),
                          SizedBox(width: 6 * s),
                          _Pill(text: tr('변경'), color: warn, scale: s),
                        ]),
                      ] else
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(
                            child: Text(
                              presc(i.targetKg ?? i.actualKg, i.targetPct,
                                  i.targetReps.isNotEmpty ? i.targetReps : (i.actualReps?.toString() ?? '')),
                              style: t(19, w: FontWeight.w900, h: 1.1),
                            ),
                          ),
                          if (i.hasActual) ...[
                            SizedBox(width: 6 * s),
                            _Pill(text: tr('완료'), color: ok, scale: s),
                          ],
                        ]),
                      if (i.targetRpe != null || i.actualRpe != null)
                        Padding(
                          padding: EdgeInsets.only(top: 1 * s),
                          child: Text(
                            i.actualRpe != null
                                ? tr('RPE {0} (목표 {1})', [_n(i.actualRpe!), i.targetRpe == null ? '-' : _n(i.targetRpe!)])
                                : tr('목표 RPE {0}', [_n(i.targetRpe!)]),
                            style: t(10, color: muted),
                          ),
                        ),
                      SizedBox(height: 7 * s),
                      Container(height: 1, color: Colors.white.withValues(alpha: 0.08)),
                      SizedBox(height: 7 * s),
                    ],
                    // 지금 렙
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('REP', style: t(10, color: muted, w: FontWeight.w800)),
                        SizedBox(width: 6 * s),
                        Text('${cur != null ? done + 1 : done}', style: t(22, color: neon, w: FontWeight.w900, h: 1)),
                        Text(
                          target != null ? ' / $target' : ' / ${data.reps.length}',
                          style: t(13, color: muted, w: FontWeight.w800, h: 1.3),
                        ),
                      ],
                    ),
                    SizedBox(height: 5 * s),
                    _RepDots(
                      total: math.max(target ?? 0, data.reps.length),
                      target: target,
                      done: done,
                      inProgress: cur != null,
                      scale: s,
                    ),
                    SizedBox(height: 7 * s),
                    // 바 속도
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Icon(
                          (speed ?? 0) > 0.05
                              ? Icons.arrow_upward_rounded
                              : (speed ?? 0) < -0.05
                                  ? Icons.arrow_downward_rounded
                                  : Icons.remove_rounded,
                          size: 14 * s,
                          color: (speed ?? 0) > 0.05 ? neon : muted,
                        ),
                        SizedBox(width: 2 * s),
                        Text(
                          data.isRel
                              ? (speed == null || data.bestMcv <= 0 ? '0' : '${(speed.abs() / data.bestMcv * 100).round()}')
                              : (speed == null || speed.abs() < 0.05 ? '0.00' : speed.abs().toStringAsFixed(2)),
                          style: t(16, w: FontWeight.w900, h: 1),
                        ),
                        Text(data.isRel ? ' %' : ' m/s', style: t(10, color: muted, w: FontWeight.w700, h: 1.4)),
                      ],
                    ),
                    if (cur != null || last != null)
                      Padding(
                        padding: EdgeInsets.only(top: 3 * s),
                        child: Text(
                          [
                            tr('{0}렙 평균 {1}', [
                              (cur ?? last)!.n,
                              data.isRel
                                  ? '${((cur ?? last)!.mcv / math.max(data.bestMcv, 1e-6) * 100).round()}%'
                                  : (cur ?? last)!.mcv.toStringAsFixed(2),
                            ]),
                            if (loss != null) tr('감소 {0}%', [loss.toStringAsFixed(0)]),
                          ].join(' · '),
                          style: t(10, color: (loss ?? 0) >= 20 ? warn : muted),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.scale});
  final String text;
  final Color color;
  final double scale;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 2 * scale),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(6 * scale),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Text(text, style: TextStyle(color: color, fontSize: 9 * scale, fontWeight: FontWeight.w800)),
      );
}

/// 렙 점: 끝난 렙 ●, 진행 중 ◉, 남은 렙 ○, 목표를 넘긴 렙은 주황
class _RepDots extends StatelessWidget {
  const _RepDots({
    required this.total,
    required this.target,
    required this.done,
    required this.inProgress,
    required this.scale,
  });

  final int total;
  final int? target;
  final int done;
  final bool inProgress;
  final double scale;

  @override
  Widget build(BuildContext context) {
    if (total <= 0) return const SizedBox.shrink();
    final d = 9.0 * scale;
    return Wrap(
      spacing: 4 * scale,
      runSpacing: 4 * scale,
      children: [
        for (var k = 0; k < total; k++)
          Builder(builder: (_) {
            final over = target != null && k >= target!;
            final c = over ? SetHud.warn : SetHud.neon;
            final isDone = k < done;
            final isCur = inProgress && k == done;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: d,
              height: d,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDone ? c : (isCur ? c.withValues(alpha: 0.35) : Colors.transparent),
                border: Border.all(color: isDone || isCur ? c : Colors.white.withValues(alpha: 0.3), width: 1.4),
                boxShadow: isCur ? [BoxShadow(color: c.withValues(alpha: 0.6), blurRadius: 6 * scale)] : null,
              ),
            );
          }),
      ],
    );
  }
}
