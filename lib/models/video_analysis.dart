/// 운동 영상 분석 (관절 스켈레톤 + 바 경로·속도)

/// 동작이 무너진 지점: 몇 번째 렙, 올라가는 구간의 몇 % 지점, 무엇이 얼마나 평균과 달랐나
class Breakdown {
  const Breakdown({required this.n, required this.metric, required this.phase, required this.delta,
      required this.unit, required this.t});
  final int n; // 렙 번호 (렙 기록 안에서는 0)
  final String metric; // bar / knee / hip / elbow / back
  final double phase; // 0~1 (올라가는 구간 기준)
  final double delta; // 평균과의 차이 (+: 앞으로·더 큼)
  final String unit; // cm / % / deg
  final double t; // 영상 시간 (초)

  static Breakdown? fromMap(Object? o) {
    if (o is! Map) return null;
    final m = o.cast<String, dynamic>();
    return Breakdown(
      n: (m['n'] as num?)?.toInt() ?? 0,
      metric: m['metric'] as String? ?? 'bar',
      phase: (m['phase'] as num?)?.toDouble() ?? 0,
      delta: (m['delta'] as num?)?.toDouble() ?? 0,
      unit: m['unit'] as String? ?? 'cm',
      t: (m['t'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// 렙 하나의 바 속도 기록
class AnalysisRep {
  const AnalysisRep({
    required this.n,
    required this.t0,
    required this.t1,
    required this.mcv,
    required this.pcv,
    required this.rom,
    required this.devCm,
    this.lossPct,
    this.rel = false,
    this.devBar,
    this.devAng = const {},
    this.worst,
  });

  /// 상대 속도 모드: m/s 대신 영상높이/s (렙끼리 비교용), devCm 은 이동 거리 대비 %
  final bool rel;
  final double? devBar; // 평균 동작 대비 바 위치 차이 (cm, 상대 모드는 %)
  final Map<String, double> devAng; // 평균 대비 관절 각도 차이 (°)
  final Breakdown? worst; // 이 렙에서 가장 크게 벗어난 곳

  final int n;
  final double t0, t1; // 올라가는 구간 (초)
  final double mcv; // 평균 속도 m/s
  final double pcv; // 최고 속도 m/s
  final double rom; // 이동 거리 m
  final double devCm; // 앞뒤 흔들림 최대 cm
  final double? lossPct; // 첫 렙 대비 마지막 렙 속도 감소 %

  static double _d(Object? v) => (v as num?)?.toDouble() ?? 0;

  factory AnalysisRep.fromMap(Map<String, dynamic> m) => AnalysisRep(
        n: (m['n'] as num?)?.toInt() ?? 0,
        t0: _d(m['t0']),
        t1: _d(m['t1']),
        mcv: _d(m['mcv']),
        pcv: _d(m['pcv']),
        rom: _d(m['rom']),
        devCm: _d(m['dev_cm']),
        lossPct: (m['loss_pct'] as num?)?.toDouble(),
        rel: m['rel'] == true,
        devBar: (m['dev_bar'] as num?)?.toDouble(),
        devAng: {
          for (final e in ((m['dev_ang'] as Map?) ?? const {}).entries)
            e.key.toString(): (e.value as num).toDouble()
        },
        worst: Breakdown.fromMap(m['worst']),
      );
}

/// 분석 요청 상태 + 요약 (DB: video_analyses)
class VideoAnalysis {
  const VideoAnalysis({
    required this.id,
    required this.videoId,
    required this.status,
    this.error,
    this.dataPath,
    this.reps = const [],
    this.warnings = const [],
    this.hasPose = false,
    this.lossPct,
    this.finishedAt,
    this.exercise,
    this.camera,
    this.track,
    this.scale,
    this.breakdown,
    this.consistency,
  });

  final String? track; // plate / dumbbell / body
  final String? scale; // 실제 쓴 속도 기준: plate / height / relative
  final Breakdown? breakdown; // 가장 크게 무너진 렙·지점
  final int? consistency; // 렙 일관성 점수 0~100
  bool get isRel => scale == 'relative' || reps.any((r) => r.rel);

  final String id;
  final String? exercise; // squat / bench / deadlift / other
  final String? camera; // side / diagonal / front / head
  final String videoId;
  final String? finishedAt; // 결과가 바뀌었는지 확인용
  final String status; // queued / processing / done / failed
  final String? error;
  final String? dataPath;
  final List<AnalysisRep> reps;
  final List<String> warnings;
  final bool hasPose;
  final double? lossPct;

  bool get isWaiting => status == 'queued' || status == 'processing';
  bool get isDone => status == 'done';
  bool get isFailed => status == 'failed';

  double? get bestMcv => reps.isEmpty ? null : reps.map((r) => r.mcv).reduce((a, b) => a > b ? a : b);
  double? get maxDevCm => reps.isEmpty ? null : reps.map((r) => r.devCm).reduce((a, b) => a > b ? a : b);

  factory VideoAnalysis.fromMap(Map<String, dynamic> m) {
    final s = (m['summary'] as Map?)?.cast<String, dynamic>() ?? const {};
    return VideoAnalysis(
      id: m['id'] as String,
      videoId: m['video_id'] as String,
      status: m['status'] as String? ?? 'queued',
      error: m['error'] as String?,
      dataPath: m['data_path'] as String?,
      reps: [
        for (final r in (s['reps'] as List? ?? const []))
          AnalysisRep.fromMap((r as Map).cast<String, dynamic>())
      ],
      warnings: [for (final w in (s['warnings'] as List? ?? const [])) w.toString()],
      hasPose: s['has_pose'] == true,
      lossPct: (s['loss_pct'] as num?)?.toDouble(),
      finishedAt: m['finished_at'] as String?,
      exercise: m['exercise'] as String?,
      camera: m['camera'] as String?,
      track: m['track'] as String?,
      scale: s['scale'] as String? ?? m['scale'] as String?,
      breakdown: Breakdown.fromMap(s['breakdown']),
      consistency: (s['consistency'] as num?)?.toInt(),
    );
  }
}

/// 프레임 하나: 바 위치 + 관절 17개 (모두 영상 크기 대비 비율 0~1)
class AnalysisFrame {
  const AnalysisFrame(this.t, this.bar, this.kp, {this.filled = false});

  /// 원판을 놓쳐서 손목 움직임으로 메운 위치인지
  final bool filled;
  final double t;
  final List<double>? bar; // [x, y]
  final List<List<double>>? kp; // [[x, y, 신뢰도, (유추=1)] x 17]

  /// 가려져서 계산으로 채운 관절인지
  bool inferred(int j) {
    final k = kp?[j];
    return k != null && k.length > 3 && k[3] >= 1;
  }
}

/// 영상 위에 그릴 전체 좌표 (저장소의 analysis.json)
class AnalysisData {
  AnalysisData({
    required this.fps,
    required this.width,
    required this.height,
    required this.frames,
    required this.reps,
    this.mPerPx,
    this.plateR,
    this.sideView = true,
    this.lying = false,
    this.exercise,
    this.camera,
    this.track,
    this.joint,
    this.setup = const [],
    this.scale = 'plate',
    this.accuracy = 'side',
    this.breakdown,
    this.consistency,
  });

  final double fps;
  final int width, height;
  final List<AnalysisFrame> frames;
  final List<AnalysisRep> reps;
  final double? mPerPx; // 원본 픽셀 1개 = 몇 m
  final double? plateR; // 원판 반지름 (긴 변 대비 비율)
  final bool sideView; // 옆모습 영상이면 관절 각도 표시
  final bool lying; // 누운 자세(벤치 등) → 팔꿈치 각도
  final String? exercise; // squat / bench / deadlift / other
  final String? camera; // side / diagonal / front / head
  final String? track; // plate / point / joint
  final String? joint; // 관절 자동 추적이 고른 관절 (wrist / head ...)
  final List<(double, double)> setup; // 렙에서 뺀 준비 동작 구간 (덤벨 들기·자세 잡기 등)
  final String scale; // plate / height / relative
  final String accuracy; // side(측면 각도 정확) / front(좌우 대칭 정확) / ref(참고용)
  final Breakdown? breakdown;
  final int? consistency;

  /// 상대 속도 모드 (m/s 를 모를 때: 렙끼리 비교만)
  bool get isRel => scale == 'relative';

  /// 가장 빠른 렙의 평균 속도 (상대 모드에서 %로 보여 줄 기준)
  double get bestMcv => reps.isEmpty ? 0 : reps.map((r) => r.mcv).reduce((a, b) => a > b ? a : b);

  /// 프레임별 바 위아래 속도 (m/s, 올라가면 +). 떨림 줄인 값
  late final List<double?> speeds = _speeds();

  List<double?> _speeds() {
    // 상대 모드: 영상 높이 = 1 단위 (영상높이/s)
    final m = mPerPx ?? (isRel ? 1 / height : null);
    final n = frames.length;
    if (m == null || n < 5) return List<double?>.filled(n, null);
    // 1) 앞뒤 2프레임 차이로 속도
    final raw = List<double?>.filled(n, null);
    for (var i = 0; i < n; i++) {
      final a = frames[(i - 2).clamp(0, n - 1)].bar;
      final b = frames[(i + 2).clamp(0, n - 1)].bar;
      final da = (i - 2).clamp(0, n - 1), db = (i + 2).clamp(0, n - 1);
      if (a == null || b == null || db == da) continue;
      raw[i] = -(b[1] - a[1]) * height * m / ((db - da) / fps);
    }
    // 2) 이동 평균 (약 0.1초)
    final w = (fps * 0.05).round().clamp(1, 6).toInt();
    final out = List<double?>.filled(n, null);
    for (var i = 0; i < n; i++) {
      if (raw[i] == null) continue;
      var s = 0.0, c = 0;
      for (var j = i - w; j <= i + w; j++) {
        if (j < 0 || j >= n || raw[j] == null) continue;
        s += raw[j]!;
        c++;
      }
      out[i] = s / c;
    }
    return out;
  }

  static List<double>? _pt(Object? v) =>
      v is List && v.length >= 2 ? [for (final x in v) (x as num).toDouble()] : null;

  factory AnalysisData.fromMap(Map<String, dynamic> m) => AnalysisData(
        fps: (m['fps'] as num?)?.toDouble() ?? 30,
        width: (m['width'] as num?)?.toInt() ?? 1,
        height: (m['height'] as num?)?.toInt() ?? 1,
        mPerPx: (m['m_per_px'] as num?)?.toDouble(),
        plateR: (m['plate_r'] as num?)?.toDouble(),
        sideView: m['side_view'] as bool? ?? true,
        lying: m['lying'] as bool? ?? false,
        exercise: m['exercise'] as String?,
        camera: m['camera'] as String?,
        track: m['track'] as String?,
        joint: m['joint'] as String?,
        setup: [
          for (final x in (m['setup'] as List? ?? const []))
            if (x is Map) (((x['t0'] as num?) ?? 0).toDouble(), ((x['t1'] as num?) ?? 0).toDouble())
        ],
        scale: m['scale'] as String? ?? 'plate',
        accuracy: m['accuracy'] as String? ?? ((m['side_view'] as bool? ?? true) ? 'side' : 'ref'),
        breakdown: Breakdown.fromMap(m['breakdown']),
        consistency: (m['consistency'] as num?)?.toInt(),
        reps: [
          for (final r in (m['reps'] as List? ?? const []))
            AnalysisRep.fromMap((r as Map).cast<String, dynamic>())
        ],
        frames: [
          for (final f in (m['frames'] as List? ?? const []))
            AnalysisFrame(
              ((f as Map)['t'] as num?)?.toDouble() ?? 0,
              _pt(f['bar']),
              f['kp'] is List ? [for (final k in f['kp'] as List) _pt(k)!] : null,
              filled: f['fill'] == 1,
            )
        ],
      );

  /// 재생 위치(초)의 프레임 번호
  int indexAt(double sec) {
    if (frames.isEmpty) return 0;
    return (sec * fps).round().clamp(0, frames.length - 1);
  }

  /// 그 순간의 렙 (올라가는 구간 안이면)
  AnalysisRep? repAt(double sec) {
    for (final r in reps) {
      if (sec >= r.t0 - 0.05 && sec <= r.t1 + 0.4) return r;
    }
    return null;
  }

  /// 그 순간 바의 위아래 속도 (m/s, 올라가면 +)
  double? speedAt(int i) => (i >= 0 && i < speeds.length) ? speeds[i] : null;
}
