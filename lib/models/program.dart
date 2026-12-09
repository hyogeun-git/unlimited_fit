import '../i18n/i18n.dart';
import '../services/units.dart';
import 'metrics.dart';
/// 운동 프로그램 데이터 모델
/// Program(프로그램) → ProgramDay(주차·일차) → ProgramExercise(종목)

double? _toDouble(dynamic v) => v == null ? null : (v as num).toDouble();
int? _toInt(dynamic v) => v == null ? null : (v as num).toInt();

/// 숫자 표시용: 100.0 → "100", 72.5 → "72.5"
String fmtNum(double? v) {
  if (v == null) return '';
  return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

/// 세트 하나의 처방 (세트별로 다르게 줄 때)
class SetPlan {
  SetPlan({this.reps = '', this.weightKg, this.percent1rm, this.rpe, this.rir});

  String reps;
  double? weightKg;
  double? percent1rm;
  double? rpe;
  double? rir; // 실패까지 남길 횟수 (RIR 지표를 켰을 때)

  factory SetPlan.fromMap(Map<String, dynamic> m) => SetPlan(
        reps: (m['reps'] ?? '').toString(),
        weightKg: _toDouble(m['weight_kg']),
        percent1rm: _toDouble(m['percent_1rm']),
        rpe: _toDouble(m['rpe']),
        rir: _toDouble(m['rir']),
      );

  Map<String, dynamic> toMap() => {
        if (reps.trim().isNotEmpty) 'reps': reps.trim(),
        if (weightKg != null) 'weight_kg': weightKg,
        if (percent1rm != null) 'percent_1rm': percent1rm,
        if (rpe != null) 'rpe': rpe,
        if (rir != null) 'rir': rir,
      };

  SetPlan copy() =>
      SetPlan(reps: reps, weightKg: weightKg, percent1rm: percent1rm, rpe: rpe, rir: rir);

  /// "5회 · 100kg · 80% · RPE 8"
  String get summary => [
        if (reps.trim().isNotEmpty) tr('{0}회', [reps.trim()]),
        if (weightKg != null) fmtW(weightKg),
        if (percent1rm != null) '${fmtNum(percent1rm)}%',
        if (rpe != null) 'RPE ${fmtNum(rpe)}',
        if (rir != null) 'RIR ${fmtNum(rir)}',
      ].join(' · ');
}

/// 세트 하나의 목표 (애슬릿 기록 화면에서 칸 안내용)
class SetTarget {
  const SetTarget({this.reps = '', this.weightKg, this.rpe, this.rir});
  final String reps;
  final double? weightKg;
  final double? rpe;
  final double? rir;
}

class ProgramExercise {
  ProgramExercise({
    this.id,
    this.name = '',
    this.sets,
    this.reps = '',
    this.weightKg,
    this.percent1rm,
    this.rpe,
    this.restSec,
    this.memo = '',
    List<SetPlan>? setPlan,
    this.superset = false,
    Map<String, dynamic>? metrics,
  })  : setPlan = setPlan ?? [],
        metrics = metrics ?? {};

  /// 추가 지표·숨긴 칸 (metrics.dart 참고)
  ///  {"on": ["rir", "tempo"], "off": ["pct"], "rir": 2, "tempo": "3-1-1-0"}
  Map<String, dynamic> metrics;

  List<String> get metricsOn => [for (final k in (metrics['on'] as List? ?? const [])) k.toString()];
  List<String> get metricsOff => [for (final k in (metrics['off'] as List? ?? const [])) k.toString()];
  bool isOn(String k) => metricsOn.contains(k);
  bool isOff(String k) => metricsOff.contains(k);
  bool get hasCustomMetrics => metricsOn.isNotEmpty || metricsOff.isNotEmpty;

  /// 추가 지표 켜기/끄기 (끄면 값도 지움)
  void setMetricOn(String k, bool on) {
    final list = metricsOn..remove(k);
    if (on) list.add(k);
    list.sort((a, b) => extraMetrics.indexOf(a).compareTo(extraMetrics.indexOf(b)));
    metrics['on'] = list;
    if (!on) {
      metrics.remove(k);
      if (k == 'rir') {
        for (final sp in setPlan) {
          sp.rir = null;
        }
      }
    }
  }

  /// 기본 칸 숨기기/보이기 (숨기면 값도 지움: 안 보이는 값이 무게 계산에 끼지 않게)
  void setBaseHidden(String k, bool hidden) {
    final list = metricsOff..remove(k);
    if (hidden) list.add(k);
    metrics['off'] = list;
    if (hidden) {
      switch (k) {
        case 'weight':
          weightKg = null;
          for (final sp in setPlan) {
            sp.weightKg = null;
          }
        case 'pct':
          percent1rm = null;
          for (final sp in setPlan) {
            sp.percent1rm = null;
          }
        case 'rpe':
          rpe = null;
          for (final sp in setPlan) {
            sp.rpe = null;
          }
        case 'rest':
          restSec = null;
      }
    }
  }

  Object? metric(String k) => metrics[k];
  void setMetric(String k, Object? v) => v == null ? metrics.remove(k) : metrics[k] = v;

  double? get rir => (metrics['rir'] as num?)?.toDouble();

  /// 저장용: 빈 목록·빈 값은 빼고
  Map<String, dynamic> get metricsJson {
    final m = <String, dynamic>{};
    final on = metricsOn, off = metricsOff;
    if (on.isNotEmpty) m['on'] = on;
    if (off.isNotEmpty) m['off'] = off;
    for (final k in on) {
      final v = metrics[k];
      if (v != null) m[k] = v;
    }
    return m;
  }

  String? id;
  String name;
  int? sets;
  String reps;
  double? weightKg;
  double? percent1rm;
  double? rpe;
  int? restSec;
  String memo;

  /// 비어 있으면 '모든 세트 같게', 있으면 세트마다 다른 처방
  List<SetPlan> setPlan;

  /// true면 바로 앞 종목과 슈퍼세트로 묶음
  bool superset;

  bool get perSet => setPlan.isNotEmpty;

  /// 계획한 세트 수
  int get plannedSets => perSet ? setPlan.length : (sets ?? 1);

  /// n번째 세트(1부터)의 목표
  SetTarget targetFor(int setNo) {
    if (perSet && setNo >= 1 && setNo <= setPlan.length) {
      final s = setPlan[setNo - 1];
      return SetTarget(reps: s.reps, weightKg: s.weightKg, rpe: s.rpe, rir: s.rir);
    }
    return SetTarget(reps: reps, weightKg: weightKg, rpe: rpe, rir: rir);
  }

  factory ProgramExercise.fromMap(Map<String, dynamic> m) => ProgramExercise(
        id: m['id'] as String?,
        name: (m['name'] as String?) ?? '',
        sets: _toInt(m['sets']),
        reps: (m['reps'] as String?) ?? '',
        weightKg: _toDouble(m['weight_kg']),
        percent1rm: _toDouble(m['percent_1rm']),
        rpe: _toDouble(m['rpe']),
        restSec: _toInt(m['rest_sec']),
        memo: (m['memo'] as String?) ?? '',
        setPlan: ((m['set_plan'] as List?) ?? const [])
            .map((e) => SetPlan.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
        superset: (m['superset'] as bool?) ?? false,
        metrics: Map<String, dynamic>.from((m['metrics'] as Map?) ?? const {}),
      );

  /// 템플릿·복사용 (id 없이, 순서 없이)
  Map<String, dynamic> toJson() => {
        'name': name.trim(),
        'sets': sets,
        'reps': reps.trim().isEmpty ? null : reps.trim(),
        'weight_kg': weightKg,
        'percent_1rm': percent1rm,
        'rpe': rpe,
        'rest_sec': restSec,
        'memo': memo.trim().isEmpty ? null : memo.trim(),
        'set_plan': perSet ? setPlan.map((s) => s.toMap()).toList() : null,
        'superset': superset,
        'metrics': metricsJson,
      };

  Map<String, dynamic> toMap(String dayId, int sort) => {
        'day_id': dayId,
        'sort': sort,
        ...toJson(),
        // 세트별 처방이면 세트 수를 맞춰 둠 (애슬릿 화면·통계용)
        if (perSet) 'sets': setPlan.length,
      };

  /// 새 프로그램으로 복사할 때 (id 없이)
  ProgramExercise copy() => ProgramExercise(
        name: name,
        sets: sets,
        reps: reps,
        weightKg: weightKg,
        percent1rm: percent1rm,
        rpe: rpe,
        restSec: restSec,
        memo: memo,
        setPlan: setPlan.map((s) => s.copy()).toList(),
        superset: superset,
        metrics: Map<String, dynamic>.from(metricsJson),
      );

  /// "5세트 × 5회 · 100kg · 80% · RPE 8 · 휴식 180초"
  /// 세트별 처방이면 "3세트 (5·3·1회 · 100~120kg · RPE 7~9) · 휴식 180초"
  String get summary {
    final parts = <String>[];
    if (perSet) {
      String range(Iterable<double?> vs, String Function(String) f) {
        final list = vs.whereType<double>().toList();
        if (list.isEmpty) return '';
        list.sort();
        final a = fmtNum(list.first), b = fmtNum(list.last);
        return f(a == b ? a : '$a~$b');
      }

      final repsText = setPlan.map((s) => s.reps.trim()).where((r) => r.isNotEmpty).join('·');
      final inner = [
        if (repsText.isNotEmpty) tr('{0}회', [repsText]),
        range(setPlan.map((s) => Units.disp(s.weightKg)), (v) => '$v${Units.w}'),
        range(setPlan.map((s) => s.percent1rm), (v) => '$v%'),
        range(setPlan.map((s) => s.rpe), (v) => 'RPE $v'),
      ].where((t) => t.isNotEmpty).join(' · ');
      parts.add(inner.isEmpty ? trBoth('${setPlan.length}세트', '${setPlan.length} sets') : tr('{0}세트 ({1})', [setPlan.length, inner])); // i18n-ignore
    } else {
      if (sets != null && reps.isNotEmpty) {
        parts.add(tr('{0}세트 × {1}회', [sets, reps]));
      } else if (sets != null) {
        parts.add(trBoth('$sets세트', '$sets sets')); // i18n-ignore
      } else if (reps.isNotEmpty) {
        parts.add(tr('{0}회', [reps]));
      }
      if (weightKg != null) parts.add(fmtW(weightKg));
      if (percent1rm != null) parts.add('${fmtNum(percent1rm)}%');
      if (rpe != null) parts.add('RPE ${fmtNum(rpe)}');
    }
    // 추가 지표 (RIR·템포·AMRAP·시간·라운드·거리·칼로리·높이)
    for (final k in metricsOn) {
      if (k == 'rir' && perSet) {
        final rs = setPlan.map((s) => s.rir).whereType<double>().toSet();
        if (rs.isNotEmpty) parts.add('RIR ${rs.map(fmtNum).join('·')}');
        continue;
      }
      final t = metricText(k, metrics[k]);
      if (t.isNotEmpty) parts.add(t);
    }
    if (restSec != null) parts.add(tr('휴식 {0}초', [restSec]));
    return parts.join(' · ');
  }
}

/// 하루 종목 목록의 표시 번호
/// 슈퍼세트가 없으면 1, 2, 3… / 있으면 A, B1, B2, C… (묶인 종목은 같은 글자)
List<String> exerciseLabels(List<ProgramExercise> list) {
  final hasSuperset = list.skip(1).any((e) => e.superset);
  if (!hasSuperset) {
    return [for (var i = 0; i < list.length; i++) '${i + 1}'];
  }
  // 그룹 나누기
  final groups = <List<int>>[];
  for (var i = 0; i < list.length; i++) {
    if (i > 0 && list[i].superset) {
      groups.last.add(i);
    } else {
      groups.add([i]);
    }
  }
  final labels = List.filled(list.length, '');
  for (var g = 0; g < groups.length; g++) {
    final letter = String.fromCharCode(65 + (g % 26));
    final grp = groups[g];
    for (var k = 0; k < grp.length; k++) {
      labels[grp[k]] = grp.length == 1 ? letter : '$letter${k + 1}';
    }
  }
  return labels;
}

/// 원판 단위로 반올림 (기본 2.5kg)
double roundToPlate(double kg, {double step = 2.5}) =>
    (kg / step).round() * step;

class ProgramDay {
  ProgramDay({
    this.id,
    required this.week,
    required this.day,
    this.title = '',
    List<ProgramExercise>? exercises,
  }) : exercises = exercises ?? [];

  String? id;
  int week;
  int day; // 1~7
  String title;
  List<ProgramExercise> exercises;

  bool get isEmpty => exercises.isEmpty && title.trim().isEmpty;

  factory ProgramDay.fromMap(Map<String, dynamic> m) {
    final exList = ((m['program_exercises'] as List?) ?? [])
        .cast<Map<String, dynamic>>()
        .toList()
      ..sort((a, b) => _toInt(a['sort'])!.compareTo(_toInt(b['sort'])!));
    return ProgramDay(
      id: m['id'] as String?,
      week: _toInt(m['week'])!,
      day: _toInt(m['day'])!,
      title: (m['title'] as String?) ?? '',
      exercises: exList.map(ProgramExercise.fromMap).toList(),
    );
  }
}

class Program {
  Program({
    this.id,
    required this.coachId,
    required this.athleteId,
    this.athleteName = '',
    this.coachName = '',
    this.title = '',
    DateTime? startDate,
    this.notes = '',
    List<int>? trainingDays,
    List<ProgramDay>? days,
  })  : startDate = startDate ?? _today(),
        trainingDays = trainingDays ?? [1, 3, 5],
        days = days ?? [];

  String? id;
  String coachId;

  /// 셀프 코칭으로 내가 짠 프로그램
  bool get isSelf => coachId.isNotEmpty && coachId == athleteId;

  /// 화면 표시용 코치 이름 (셀프 코칭이면 '셀프')
  String get coachLabel => isSelf ? tr('셀프') : coachName;
  String athleteId;
  String athleteName;
  String coachName;
  String title;
  DateTime startDate;
  String notes;

  /// 운동 요일 (1=월 … 7=일), 정렬된 상태. 개수 = 주당 운동 일수
  List<int> trainingDays;
  List<ProgramDay> days;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  int get weekCount {
    if (days.isEmpty) return 1;
    return days.map((d) => d.week).reduce((a, b) => a > b ? a : b);
  }

  ProgramDay? findDay(int week, int day) {
    for (final d in days) {
      if (d.week == week && d.day == day) return d;
    }
    return null;
  }

  /// 없으면 새로 만들어서 반환
  ProgramDay dayOf(int week, int day) {
    final found = findDay(week, day);
    if (found != null) return found;
    final created = ProgramDay(week: week, day: day);
    days.add(created);
    return created;
  }

  /// 주차 계산 기준: 시작일이 속한 주의 월요일
  DateTime get weekStart => programWeekStart(startDate);

  /// 날짜 → (주차, 요일 1=월…7=일). 시작일 전이면 null
  (int, int)? weekDayOf(DateTime date) {
    final d = DateTime(date.year, date.month, date.day);
    if (d.isBefore(startDate)) return null;
    final diff = d.difference(weekStart).inDays;
    return (diff ~/ 7 + 1, d.weekday);
  }

  /// 주차·요일 → 실제 날짜
  DateTime dateOf(int week, int day) => programDate(startDate, week, day);

  bool isTrainingDay(int day) => trainingDays.contains(day);

  /// 마지막 주의 일요일
  DateTime get endDate => dateOf(weekCount, 7);

  /// 상태: 예정 / 진행 중 / 종료
  String get statusLabel {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    if (today.isBefore(startDate)) return tr('예정');
    if (today.isAfter(endDate)) return tr('종료');
    return tr('진행 중');
  }

  factory Program.fromMap(Map<String, dynamic> m) {
    final dayList = ((m['program_days'] as List?) ?? [])
        .cast<Map<String, dynamic>>()
        .map(ProgramDay.fromMap)
        .toList()
      ..sort((a, b) =>
          a.week != b.week ? a.week.compareTo(b.week) : a.day.compareTo(b.day));
    final athlete = m['athlete'] as Map<String, dynamic>?;
    final coach = m['coach'] as Map<String, dynamic>?;
    return Program(
      id: m['id'] as String?,
      coachId: (m['coach_id'] as String?) ?? '',
      athleteId: m['athlete_id'] as String,
      athleteName: (athlete?['name'] as String?) ?? '',
      coachName: m['coach_id'] == null
          ? tr('탈퇴한')
          : (coach?['name'] as String?) ?? '',
      title: (m['title'] as String?) ?? '',
      startDate: DateTime.parse(m['start_date'] as String),
      notes: (m['notes'] as String?) ?? '',
      trainingDays: ((m['training_days'] as List?) ??
              const [1, 2, 3, 4, 5, 6, 7])
          .map((e) => (e as num).toInt())
          .toList()
        ..sort(),
      days: dayList,
    );
  }
}

/// 시작일이 속한 주의 월요일
DateTime programWeekStart(DateTime start) =>
    DateTime(start.year, start.month, start.day - (start.weekday - 1));

/// 프로그램 시작일 + 주차·요일(1=월…7=일) → 실제 날짜
DateTime programDate(DateTime start, int week, int day) {
  final ws = programWeekStart(start);
  return DateTime(ws.year, ws.month, ws.day + (week - 1) * 7 + (day - 1));
}

const _weekdayKo = ['월', '화', '수', '목', '금', '토', '일']; // i18n-ignore
List<String> get weekdayNames => [for (final s in _weekdayKo) tr(s)];

/// 1=월 … 7=일 → "월"
String weekdayName(int day) => weekdayNames[day - 1];

/// 날짜 표시: 2026-11-24 → "11/24(화)"
String fmtDate(DateTime d) => '${d.month}/${d.day}(${weekdayName(d.weekday)})';

/// 날짜만 표시: "11/24"
String fmtMonthDay(DateTime d) => '${d.month}/${d.day}';

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
