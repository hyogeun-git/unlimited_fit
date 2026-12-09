import 'dart:math' as math;

import 'video_analysis.dart';

/// 속도 기반 훈련(VBT) 계산
///  - 무게-속도 곡선(직선)으로 오늘의 1RM 추정
///  - 평소 대비 오늘 속도(컨디션)
///  - 세트 안 속도 감소 추세로 남은 렙(RIR) 추정
///  - 속도 감소 20% → 세트 종료 기준
///
/// 모두 "추정"이에요. 같은 사람·같은 종목 데이터가 쌓일수록 정확해져요.

/// 분석된 세트 하나 (무게 + 렙별 평균 속도)
class VelocityPoint {
  const VelocityPoint({
    required this.videoId,
    required this.createdAt,
    required this.weight,
    required this.mcvs,
    required this.isCurrent,
    this.rel = false,
  });

  final bool rel; // 상대 속도 분석 (m/s 아님 → 무게-속도 계산에서 뺌)
  final String videoId;
  final DateTime createdAt;
  final double? weight; // kg (세트 기록이 없으면 null)
  final List<double> mcvs; // 렙별 평균 속도 m/s
  final bool isCurrent;

  /// 세트에서 가장 빠른 렙 (무게-속도 곡선에 씀)
  double? get best => mcvs.isEmpty || rel ? null : mcvs.reduce(math.max);

  factory VelocityPoint.fromMap(Map<String, dynamic> m) => VelocityPoint(
        videoId: m['video_id'] as String,
        createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
        weight: (m['weight'] as num?)?.toDouble(),
        mcvs: [
          for (final r in (m['reps'] as List? ?? const []))
            if ((r as Map)['mcv'] is num) (r['mcv'] as num).toDouble()
        ],
        isCurrent: m['is_current'] == true,
        rel: (m['reps'] as List? ?? const []).any((r) => r is Map && r['rel'] == true),
      );
}

/// 직선 v = slope * kg + intercept
class LoadVelocityFit {
  const LoadVelocityFit(this.slope, this.intercept, this.n, this.maxKg);
  final double slope, intercept;
  final int n; // 쓴 세트 수
  final double maxKg; // 쓴 세트 중 가장 무거운 무게

  double velocityAt(double kg) => slope * kg + intercept;
  double kgAt(double v) => (v - intercept) / slope;

  /// 무게 2가지 이상 + 무거울수록 느려질 때만
  static LoadVelocityFit? of(List<VelocityPoint> pts) {
    final xs = <double>[], ys = <double>[];
    for (final p in pts) {
      final w = p.weight, v = p.best;
      if (w == null || v == null || w <= 0 || v <= 0) continue;
      xs.add(w);
      ys.add(v);
    }
    if (xs.length < 2 || xs.toSet().length < 2) return null;
    final n = xs.length;
    final mx = xs.reduce((a, b) => a + b) / n, my = ys.reduce((a, b) => a + b) / n;
    var sxy = 0.0, sxx = 0.0;
    for (var i = 0; i < n; i++) {
      sxy += (xs[i] - mx) * (ys[i] - my);
      sxx += (xs[i] - mx) * (xs[i] - mx);
    }
    if (sxx == 0) return null;
    final slope = sxy / sxx;
    if (slope >= 0) return null; // 무거운데 더 빠르면 측정이 이상한 것
    return LoadVelocityFit(slope, my - slope * mx, n, xs.reduce(math.max));
  }
}

class VbtReport {
  const VbtReport({
    required this.mvt,
    this.weight,
    this.e1rm,
    this.e1rmToday = false,
    this.e1rmSets = 0,
    this.readinessPct,
    this.rir,
    this.nearLimit = false,
    this.lossPct,
    this.e1rmSupported = true,
    this.rel = false,
  });

  final bool e1rmSupported; // 이 종목이 1RM 추정 대상인지
  final bool rel; // 상대 속도 분석 (m/s 계산 없음)
  final double? mvt; // 이 종목 1RM 때 속도 (일반적인 기준값, 연구로 정해지지 않은 종목은 null)
  final double? weight; // 이 세트 무게
  final double? e1rm; // 오늘(또는 최근) 추정 1RM
  final bool e1rmToday; // 오늘 세트들만으로 계산했는지
  final int e1rmSets;
  final double? readinessPct; // 평소 같은 무게 예상 속도 대비 % (+ 빠름)
  final int? rir; // 실패까지 남은 렙 (추정)
  final bool nearLimit; // 마지막 렙이 거의 한계 속도
  final double? lossPct; // 첫 렙 대비 마지막 렙 속도 감소 %

  static const lossLimit = 20.0; // 세트 종료 기준 속도 감소 %
  bool get stopReached => (lossPct ?? 0) >= lossLimit;
}

class Vbt {
  /// 1RM 때 바 속도 (최소 속도 기준, 연구에서 흔히 쓰는 값)
  static const mvtByExercise = <String, double>{
    'squat': 0.30,
    'bench': 0.17,
    'deadlift': 0.15,
    'pullup': 0.23,
    'pullup_w': 0.23,
  };

  /// 1RM 추정은 바벨 3대 운동만 (풀업·딥스는 몸무게가 섞여서, 덤벨은 기준값이 없어서)
  static const e1rmExercises = {'squat', 'bench', 'deadlift'};

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  static VbtReport build({
    required List<VelocityPoint> points,
    required String? exercise,
    required List<AnalysisRep> reps,
  }) {
    final mvt = mvtByExercise[exercise ?? 'other'];
    final rel = reps.any((r) => r.rel);
    VelocityPoint? cur;
    for (final p in points) {
      if (p.isCurrent) cur = p;
    }
    final day = cur?.createdAt ?? DateTime.now();

    // 1) 추정 1RM: 오늘 무게가 다른 세트 2개 이상이면 오늘 것만, 아니면 최근 90일
    double? e1rm;
    var today = false;
    var sets = 0;
    final todayPts = [for (final p in points) if (_sameDay(p.createdAt, day)) p];
    var fit = (mvt == null || rel || !e1rmExercises.contains(exercise)) ? null : LoadVelocityFit.of(todayPts);
    final canE1rm = mvt != null && !rel && e1rmExercises.contains(exercise);
    if (fit != null) {
      today = true;
    } else if (canE1rm) {
      final all = [for (final p in points) if (p.weight != null && p.best != null) p];
      fit = all.length >= 3 ? LoadVelocityFit.of(all) : null;
    }
    if (fit != null && mvt != null) {
      final kg = fit.kgAt(mvt);
      // 말이 안 되는 값은 버림 (가장 무거운 세트보다 가볍거나, 2배 넘게 무거움)
      if (kg.isFinite && kg >= fit.maxKg * 0.95 && kg <= fit.maxKg * 2) {
        e1rm = kg;
        sets = fit.n;
      } else {
        today = false;
      }
    }

    // 2) 컨디션: 오늘 이전 기록으로 만든 곡선에서, 이 무게의 평소 속도와 비교
    double? readiness;
    final w = cur?.weight, best = cur?.best;
    if (w != null && best != null && !rel) {
      final before = [for (final p in points) if (p.createdAt.isBefore(DateTime(day.year, day.month, day.day))) p];
      final hist = before.length >= 3 ? LoadVelocityFit.of(before) : null;
      if (hist != null) {
        final expect = hist.velocityAt(w);
        if (expect > 0.05) readiness = (best - expect) / expect * 100;
      }
    }

    // 3) 남은 렙: 렙마다 속도가 줄어드는 추세가 한계 속도에 닿을 때까지
    int? rir;
    var near = false;
    final v = [for (final r in reps) r.mcv];
    if (mvt != null && !rel && v.isNotEmpty && v.last <= mvt + 0.03) near = true;
    if (mvt != null && !rel && v.length >= 3 && !near) {
      final n = v.length;
      final mx = (n - 1) / 2, my = v.reduce((a, b) => a + b) / n;
      var sxy = 0.0, sxx = 0.0;
      for (var i = 0; i < n; i++) {
        sxy += (i - mx) * (v[i] - my);
        sxx += (i - mx) * (i - mx);
      }
      final slope = sxy / sxx; // 렙당 속도 변화
      if (slope < -0.005) {
        rir = ((v.last - mvt) / -slope).floor().clamp(0, 15).toInt();
      }
    }

    // 4) 속도 감소
    double? loss;
    if (v.length >= 2) {
      final top = v.reduce(math.max);
      if (top > 0) loss = math.max(0.0, (top - v.last) / top * 100); // 가장 빠른 렙 대비
    }

    return VbtReport(
      mvt: mvt,
      weight: w,
      e1rm: e1rm,
      e1rmToday: today,
      e1rmSets: sets,
      readinessPct: readiness,
      rir: near ? 0 : rir,
      nearLimit: near,
      lossPct: loss,
      e1rmSupported: canE1rm || (mvt != null && !rel && e1rmExercises.contains(exercise)),
      rel: rel,
    );
  }
}
