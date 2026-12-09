import '../i18n/i18n.dart';
import 'video_analysis.dart';

/// 영상 분석 종목·추적·문구 모음

/// 분석 종목 (DB 값) — 크게 나눔
const analysisExercises = [
  'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine', 'other',
];

String exerciseLabel(String? key) => switch (key) {
      'squat' => tr('스쿼트'),
      'bench' => tr('벤치프레스'),
      'deadlift' => tr('데드리프트'),
      'barbell' => tr('바벨 운동'),
      'dumbbell' || 'db_bench' || 'db_press' || 'db_row' || 'db_curl' => tr('덤벨 운동'),
      'kettlebell' => tr('케틀벨 운동'),
      'bodyweight' || 'pullup' || 'pullup_w' || 'dip' || 'dip_w' => tr('맨몸 운동'),
      'machine' => tr('머신 운동'),
      _ => tr('기타'),
    };

/// 종목 이름(기록)으로 분석 종목 맞히기
String guessAnalysisExercise(String? name) {
  final n = (name ?? '').toLowerCase().replaceAll(' ', '');
  bool has(List<String> ks) => ks.any(n.contains);
  if (has(['덤벨', 'dumbbell', 'db'])) return 'dumbbell'; // i18n-ignore
  if (has(['케틀벨', 'kettlebell', 'kb'])) return 'kettlebell'; // i18n-ignore
  if (has(['스쿼트', 'squat'])) return 'squat'; // i18n-ignore
  if (has(['데드', 'deadlift', 'rdl'])) return 'deadlift'; // i18n-ignore
  if (has(['벤치', 'bench'])) return 'bench'; // i18n-ignore
  if (has(['풀업', '턱걸이', '친업', 'pullup', 'pull-up', 'chinup', '딥스', 'dip', '푸시업', '푸쉬업', 'pushup', '맨몸'])) { // i18n-ignore
    return 'bodyweight';
  }
  if (has(['머신', 'machine', '케이블', 'cable', '랫풀', 'pulldown', '레그프레스', 'legpress', '펙덱', '스미스', 'smith', '티바', 't-bar', 'tbar', '체스트서포티드', '익스텐션', 'extension', '레그컬', 'legcurl'])) { // i18n-ignore
    return 'machine';
  }
  if (has(['바벨', 'barbell', '오버헤드프레스', 'ohp', '클린', 'clean', '스내치', 'snatch', '저크', 'jerk', '로우', 'row'])) { // i18n-ignore
    return 'barbell';
  }
  return 'other';
}

/// 종목별 기본 추적: 바벨 종목 → 원판(m/s), 나머지 → 자동(관절·찍은 지점 중 더 잘 따라간 쪽, 상대 속도)
String defaultTrack(String exercise) =>
    const {'squat', 'bench', 'deadlift', 'barbell'}.contains(exercise) ? 'plate' : 'auto';

String trackLabel(String? t) => switch (t) {
      'plate' => tr('원판 (속도 m/s)'),
      'auto' => tr('자동 (추천)'),
      'joint' => tr('관절만 따라가기'),
      _ => tr('찍은 곳만 따라가기'),
    };

/// 관절 자동 추적에서 고른 관절
String jointName(String? j) => switch (j) {
      'wrist' => tr('손목'),
      'elbow' => tr('팔꿈치'),
      'head' => tr('머리'),
      'shoulder' => tr('어깨'),
      'hip' => tr('엉덩이'),
      'knee' => tr('무릎'),
      _ => j ?? '',
    };

/// 종목별 기본으로 보여 줄 관절: arms 팔 / legs 다리 / full 전신
String defaultJoints(String? exercise) => switch (exercise) {
      'squat' || 'deadlift' => 'legs',
      'bench' || 'dumbbell' || 'bodyweight' || 'db_bench' || 'db_press' || 'db_row' || 'db_curl' ||
      'pullup' || 'pullup_w' || 'dip' || 'dip_w' =>
        'arms',
      _ => 'full',
    };

String jointsLabel(String j) => switch (j) {
      'arms' => tr('팔'),
      'legs' => tr('다리'),
      _ => tr('전신'),
    };

String metricLabel(String m) => switch (m) {
      'bar' => tr('바 위치'),
      'knee' => tr('무릎 각도'),
      'hip' => tr('엉덩이 각도'),
      'elbow' => tr('팔꿈치 각도'),
      'back' => tr('등 기울기'),
      _ => m,
    };

/// "3렙 · 올라오는 구간 65% 지점 · 바 위치가 다른 렙 평균보다 앞뒤로 5.7cm 벗어남"
String breakdownText(Breakdown b, {String? camera, bool withRep = true}) {
  final where = tr('올라오는 구간 {0}% 지점', [(b.phase * 100).round()]);
  String what;
  if (b.metric == 'bar') {
    final dir = camera == 'front' || camera == 'back' ? tr('좌우로') : tr('앞뒤로');
    final unit = b.unit == '%' ? tr('% (이동 거리 대비)') : 'cm';
    what = tr('{0}가 다른 렙 평균보다 {1} {2}{3} 벗어남', [metricLabel('bar'), dir, b.delta.abs().toStringAsFixed(1), unit]);
  } else {
    what = tr('{0}가 다른 렙 평균보다 {1}° {2}', [
      metricLabel(b.metric),
      b.delta.abs().toStringAsFixed(0),
      b.delta < 0 ? tr('작음') : tr('큼'),
    ]);
  }
  return [if (withRep) tr('{0}렙', [b.n]), where, what].join(' · ');
}

/// 정확도 표시
String accuracyLabel(String a) => switch (a) {
      'side' => tr('✓ 측면 · 관절 각도 정확'),
      'front' => tr('✓ 정면·후면 · 좌우 대칭 정확'),
      _ => tr('△ 참고용 (정확히 옆·정면이 아님)'),
    };
