/// 애슬릿 신체 정보 · 운동 퍼포먼스 · 데일리 체크인 · 식단 목표

import 'program.dart' show fmtNum;
import '../i18n/i18n.dart';
import '../services/units.dart';

double? _d(dynamic v) => v == null ? null : (v as num).toDouble();
int? _i(dynamic v) => v == null ? null : (v as num).toInt();

/// 탄단지(g)로 계산한 칼로리 (탄 4 · 단 4 · 지 9)
int? macroKcal(int? carbs, int? protein, int? fat) {
  if (carbs == null && protein == null && fat == null) return null;
  return (carbs ?? 0) * 4 + (protein ?? 0) * 4 + (fat ?? 0) * 9;
}

/// 추정 1RM (Epley 공식, 0.5kg 단위로 반올림). 1회면 그대로.
double estimate1rm(double weight, int reps) {
  if (reps <= 1) return weight;
  final v = weight * (1 + reps / 30);
  return (v * 2).round() / 2;
}

/// RPE 차트 (RTS 방식): 횟수 1~12 · RPE 6~10(0.5 단위) → 1RM 대비 %
/// 한 칸 = 횟수 1회 또는 RPE 0.5 차이
const _rpeChart = [
  100.0, 97.8, 95.5, 93.9, 92.2, 90.7, 89.2, 87.8, 86.3, 85.0, 83.7, 82.4, 81.1, 79.9, 78.6,
  77.4, 76.2, 75.1, 73.9, 72.3, 70.7, 69.4, 68.0, 66.7, 65.3, 64.0, 62.6, 61.3, 59.9, 58.6,
];

/// 횟수 + RPE → 1RM 대비 % (표 밖이면 null)
double? rpePercent(int reps, double rpe) {
  if (reps < 1 || reps > 12 || rpe < 6 || rpe > 10) return null;
  final r = (rpe * 2).round() / 2;
  final idx = (reps - 1) * 2 + ((10 - r) * 2).round();
  if (idx < 0 || idx >= _rpeChart.length) return null;
  return _rpeChart[idx];
}

/// 처방의 1RM 대비 %: 적어 둔 %가 우선, 없으면 횟수(숫자) + RPE로 RPE 차트
double? effectivePercent(double? pct, String reps, double? rpe) {
  if (pct != null) return pct;
  final r = int.tryParse(reps.trim());
  if (r == null || rpe == null) return null;
  return rpePercent(r, rpe);
}

/// 추정 1RM: RPE가 있으면 RPE 차트, 없으면 Epley (0.5kg 단위) — 서버와 같은 계산
double estimate1rmRpe(double weight, int reps, double? rpe) {
  final p = rpe == null ? null : rpePercent(reps, rpe);
  if (p == null) return estimate1rm(weight, reps);
  return (weight / p * 100 * 2).round() / 2;
}

/// 신체 정보
class AthleteBody {
  AthleteBody({
    this.heightCm,
    this.weightKg,
    this.sex,
    this.experienceMonths,
    this.goal = '',
  });

  double? heightCm;
  double? weightKg;
  String? sex; // 'M' / 'F'
  int? experienceMonths;
  String goal;

  bool get isEmpty =>
      heightCm == null &&
      weightKg == null &&
      sex == null &&
      experienceMonths == null &&
      goal.trim().isEmpty;

  String get sexLabel => switch (sex) { 'M' => tr('남'), 'F' => tr('여'), _ => '' };

  String get experienceLabel {
    final m = experienceMonths;
    if (m == null) return '';
    if (m < 12) return tr('{0}개월', [m]);
    final y = m ~/ 12, r = m % 12;
    return r == 0 ? tr('{0}년', [y]) : tr('{0}년 {1}개월', [y, r]);
  }

  /// 한 줄 요약: "남 · 178cm · 82.5kg · 경력 2년 6개월"
  String get summary => [
        if (sexLabel.isNotEmpty) sexLabel,
        if (heightCm != null) '${fmtNum(heightCm)}cm',
        if (weightKg != null) fmtBody(weightKg),
        if (experienceLabel.isNotEmpty) tr('경력 {0}', [experienceLabel]),
      ].join(' · ');

  factory AthleteBody.fromMap(Map<String, dynamic> m) => AthleteBody(
        heightCm: _d(m['height_cm']),
        weightKg: _d(m['weight_kg']),
        sex: m['sex'] as String?,
        experienceMonths: _i(m['experience_months']),
        goal: (m['goal'] as String?) ?? '',
      );

  Map<String, dynamic> toMap() => {
        'height_cm': heightCm,
        'weight_kg': weightKg,
        'sex': sex,
        'experience_months': experienceMonths,
        'goal': goal.trim().isEmpty ? null : goal.trim(),
      };
}

/// 퍼포먼스 종목 목록 (같은 종목을 한 이름으로 묶기 위해 고르게 함)
class LiftType {
  const LiftType(this.key, this.koName, {this.added = false});
  final String key;

  /// 한국어 이름 (서버에 저장되는 값)
  final String koName;

  /// 화면에 보이는 이름 (언어 설정 따라)
  String get name => tr(koName);
  final bool added; // true면 '추가 무게' 기준 (중량 풀업·딥스)
}

const liftTypes = [
  LiftType('squat', '스쿼트'), // i18n-ignore
  LiftType('bench', '벤치 프레스'), // i18n-ignore
  LiftType('deadlift', '데드리프트'), // i18n-ignore
  LiftType('ohp', '오버헤드 프레스'), // i18n-ignore
  LiftType('pullup', '중량 풀업', added: true), // i18n-ignore
  LiftType('dip', '중량 딥스', added: true), // i18n-ignore
];

LiftType? liftTypeOf(String key) {
  for (final t in liftTypes) {
    if (t.key == key) return t;
  }
  return null;
}

/// 종목 이름 → 퍼포먼스 종목 키 (서버의 lift_key_of 와 같은 규칙)
String? liftKeyOfName(String name) {
  final n = name.toLowerCase().replaceAll(RegExp(r'\s'), '');
  const map = {
    'squat': ['스쿼트', '백스쿼트', '바벨스쿼트', '바벨백스쿼트', '하이바스쿼트', '로우바스쿼트', // i18n-ignore
      'squat', 'backsquat', 'barbellsquat', 'barbellbacksquat', 'highbarsquat', 'lowbarsquat'],
    'bench': ['벤치', '벤치프레스', '바벨벤치프레스', '플랫벤치프레스', '바벨벤치', // i18n-ignore
      'bench', 'benchpress', 'barbellbenchpress', 'flatbenchpress'],
    'deadlift': ['데드', '데드리프트', '컨벤셔널데드리프트', '컨벤셔널데드', '스모데드리프트', '스모데드', '바벨데드리프트', // i18n-ignore
      'deadlift', 'conventionaldeadlift', 'sumodeadlift', 'barbelldeadlift'],
    'ohp': ['오버헤드프레스', '밀리터리프레스', '스탠딩프레스', '바벨오버헤드프레스', 'ohp', // i18n-ignore
      'overheadpress', 'militarypress', 'standingpress', 'barbelloverheadpress'],
    'pullup': ['중량풀업', '풀업', '턱걸이', '중량턱걸이', 'weightedpullup', 'pullup', 'pull-up', 'weightedpull-up'], // i18n-ignore
    'dip': ['중량딥스', '딥스', '중량딥', '딥', 'weighteddip', 'weighteddips', 'dip', 'dips'], // i18n-ignore
  };
  for (final e in map.entries) {
    if (e.value.contains(n)) return e.key;
  }
  return null;
}

/// 이 종목 이름에 맞는 1RM 기록 (기본 종목 또는 직접 추가한 같은 이름 종목)
PerfRecord? oneRmFor(String exerciseName, List<PerfRecord> latest) {
  final key = liftKeyOfName(exerciseName);
  final norm = exerciseName.toLowerCase().replaceAll(RegExp(r'\s'), '');
  if (norm.isEmpty) return null;
  for (final r in latest) {
    if (key != null && r.liftKey == key) return r;
    if (key == null &&
        r.liftKey == 'custom' &&
        r.liftName.toLowerCase().replaceAll(RegExp(r'\s'), '') == norm) {
      return r;
    }
  }
  return null;
}

/// 퍼포먼스 기록 한 줄 (1RM)
class PerfRecord {
  PerfRecord({
    required this.id,
    required this.liftKey,
    required this.liftName,
    required this.valueKg,
    required this.source,
    required this.recordedOn,
    this.kind = 'actual',
  });

  final String id;
  final String liftKey;
  final String liftName;
  final double valueKg;
  final String source; // manual / auto
  final DateTime recordedOn;

  /// actual: 실제로 1회 든 무게 (직접 입력·수정 가능)
  /// estimated: 운동 기록(2~12회·RPE)으로 계산한 예상 1RM (자동, 수정 불가)
  final String kind;

  bool get isEstimated => kind == 'estimated';

  /// '1RM' 또는 '예상 1RM'
  String get oneRmLabel => isEstimated ? tr('예상 1RM') : '1RM';

  bool get isAdded => liftTypeOf(liftKey)?.added ?? false;

  /// 같은 종목끼리 묶는 기준
  String get groupKey => liftKey == 'custom' ? 'custom:$liftName' : liftKey;

  String get valueLabel =>
      isAdded ? '+${fmtW(valueKg)}' : fmtW(valueKg);

  factory PerfRecord.fromMap(Map<String, dynamic> m) => PerfRecord(
        id: m['id'] as String,
        liftKey: m['lift_key'] as String,
        liftName: m['lift_name'] as String,
        valueKg: _d(m['value_kg'])!,
        source: (m['source'] as String?) ?? 'manual',
        recordedOn: DateTime.parse(m['recorded_on'] as String),
        kind: (m['kind'] as String?) ?? 'actual',
      );
}

/// 종목별 최신 기록만 (기본 종목 순서 → 직접 추가 종목)
/// 실제 1RM이 있으면 실제 1RM, 없으면 예상 1RM (무게 계산 기준)
List<PerfRecord> latestPerf(List<PerfRecord> all) {
  final actual = latestPerfOf(all, 'actual');
  final est = latestPerfOf(all, 'estimated');
  final keys = {...actual.map((r) => r.groupKey)};
  return _sortPerf([
    ...actual,
    for (final r in est)
      if (!keys.contains(r.groupKey)) r,
  ]);
}

/// 종목별 최신 기록 (실제 / 예상 중 한 종류만)
List<PerfRecord> latestPerfOf(List<PerfRecord> all, String kind) {
  final latest = <String, PerfRecord>{};
  for (final r in all) {
    if (r.kind != kind) continue;
    final cur = latest[r.groupKey];
    if (cur == null || !r.recordedOn.isBefore(cur.recordedOn)) {
      latest[r.groupKey] = r;
    }
  }
  return _sortPerf(latest.values.toList());
}

/// 이 종목의 최신 예상 1RM
PerfRecord? latestEstimatedOf(List<PerfRecord> all, String groupKey) {
  PerfRecord? best;
  for (final r in all) {
    if (r.isEstimated && r.groupKey == groupKey &&
        (best == null || !r.recordedOn.isBefore(best.recordedOn))) {
      best = r;
    }
  }
  return best;
}

/// 종목 목록 (실제·예상 합쳐서, 종목마다 하나)
List<String> perfGroups(List<PerfRecord> all) =>
    latestPerf(all).map((r) => r.groupKey).toList();

List<PerfRecord> _sortPerf(List<PerfRecord> list) {
  int order(PerfRecord r) {
    final i = liftTypes.indexWhere((t) => t.key == r.liftKey);
    return i < 0 ? 100 : i;
  }

  return list
    ..sort((a, b) {
      final c = order(a).compareTo(order(b));
      return c != 0 ? c : a.liftName.compareTo(b.liftName);
    });
}

/// 데일리 체크인
class DailyCheckin {
  DailyCheckin({
    required this.day,
    this.weightKg,
    this.sleepHours,
    this.condition,
    this.soreness,
    this.carbsG,
    this.proteinG,
    this.fatG,
    this.kcal,
    this.memo = '',
  });

  DateTime day;
  double? weightKg;
  double? sleepHours;
  int? condition; // 1~5 (5 = 아주 좋음)
  int? soreness; // 1~5 (5 = 아주 심함)
  int? carbsG;
  int? proteinG;
  int? fatG;
  int? kcal;
  String memo;

  bool get isEmpty =>
      weightKg == null &&
      sleepHours == null &&
      condition == null &&
      soreness == null &&
      carbsG == null &&
      proteinG == null &&
      fatG == null &&
      kcal == null &&
      memo.trim().isEmpty;

  bool get hasMeal =>
      carbsG != null || proteinG != null || fatG != null || kcal != null;

  factory DailyCheckin.fromMap(Map<String, dynamic> m) => DailyCheckin(
        day: DateTime.parse(m['day'] as String),
        weightKg: _d(m['weight_kg']),
        sleepHours: _d(m['sleep_hours']),
        condition: _i(m['condition']),
        soreness: _i(m['soreness']),
        carbsG: _i(m['carbs_g']),
        proteinG: _i(m['protein_g']),
        fatG: _i(m['fat_g']),
        kcal: _i(m['kcal']),
        memo: (m['memo'] as String?) ?? '',
      );
}

const _conditionKo = ['', '아주 나쁨', '나쁨', '보통', '좋음', '아주 좋음']; // i18n-ignore
const _conditionEn = ['', 'Very bad', 'Bad', 'Okay', 'Good', 'Very good'];
List<String> get conditionLabels => I18n.isEn ? _conditionEn : _conditionKo;
const _sorenessKo = ['', '없음', '약간', '보통', '심함', '아주 심함']; // i18n-ignore
const _sorenessEn = ['', 'None', 'Mild', 'Moderate', 'Severe', 'Very severe'];
List<String> get sorenessLabels => I18n.isEn ? _sorenessEn : _sorenessKo;

/// 코치 식단 목표
class NutritionTarget {
  NutritionTarget({
    this.id,
    this.coachId = '',
    this.coachName = '',
    this.carbsG,
    this.proteinG,
    this.fatG,
    this.kcal,
    this.memo = '',
    this.updatedAt,
  });

  String? id;
  String coachId;
  String coachName;
  int? carbsG;
  int? proteinG;
  int? fatG;
  int? kcal;
  String memo;
  DateTime? updatedAt;

  bool get isEmpty =>
      carbsG == null && proteinG == null && fatG == null && kcal == null;

  /// "2500kcal · 탄 320g · 단 170g · 지 65g"
  String get summary => [
        if (kcal != null) '${kcal}kcal',
        if (carbsG != null) tr('탄 {0}g', [carbsG]),
        if (proteinG != null) tr('단 {0}g', [proteinG]),
        if (fatG != null) tr('지 {0}g', [fatG]),
      ].join(' · ');

  factory NutritionTarget.fromMap(Map<String, dynamic> m) => NutritionTarget(
        id: m['id'] as String?,
        coachId: (m['coach_id'] as String?) ?? '',
        coachName: ((m['coach'] as Map?)?['name'] as String?) ?? '',
        carbsG: _i(m['carbs_g']),
        proteinG: _i(m['protein_g']),
        fatG: _i(m['fat_g']),
        kcal: _i(m['kcal']),
        memo: (m['memo'] as String?) ?? '',
        updatedAt: m['updated_at'] == null
            ? null
            : DateTime.parse(m['updated_at'] as String).toLocal(),
      );
}

/// 최근 7일 RPE 차이 (실제 − 목표)의 평균
class RpeGap {
  const RpeGap(this.avgGap, this.sets);
  final double avgGap;
  final int sets;

  /// 세트가 3개 이상일 때만 판단
  bool get enough => sets >= 3;

  /// 2 = 너무 힘듦, 1 = 조금 힘듦, 0 = 적당, -1 = 여유
  int get level {
    if (!enough) return 0;
    if (avgGap >= 1) return 2;
    if (avgGap >= 0.5) return 1;
    if (avgGap <= -1) return -1;
    return 0;
  }

  String get label => switch (level) {
        2 => tr('너무 힘들어해요'),
        1 => tr('조금 힘들어해요'),
        -1 => tr('여유 있어요'),
        _ => tr('적당해요'),
      };

  String get gapText => '${avgGap > 0 ? '+' : ''}${fmtNum(avgGap)}';

  factory RpeGap.fromMap(Map<String, dynamic> m) => RpeGap(
        _d(m['avg_gap']) ?? 0,
        _i(m['sets']) ?? 0,
      );
}
