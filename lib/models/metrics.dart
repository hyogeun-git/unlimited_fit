import '../i18n/i18n.dart';
import 'program.dart' show fmtNum;

/// 프로그램 운동 지표 (코치가 종목마다 +/− 로 켜고 끄는 칸)
///
/// 기본 칸: 세트 · 횟수 · 무게 · %1RM · RPE · 휴식 — 무게·%1RM·RPE·휴식은 숨길 수 있어요
/// 추가 지표: RIR · 템포 · 방식(AMRAP/EMOM/For Time) · 시간 · 라운드 · 거리 · 칼로리 · 높이
///
/// 저장: program_exercises.metrics = {"on": [...], "off": [...], "rir": 2, "tempo": "3-1-1-0", ...}

/// 추가 지표 (켜는 순서 = 보여 주는 순서)
const extraMetrics = ['rir', 'tempo', 'format', 'time_sec', 'rounds', 'distance_m', 'calories', 'height_cm'];

/// 숨길 수 있는 기본 칸
const hideableBase = ['weight', 'pct', 'rpe', 'rest'];

/// 애슬릿이 결과로 적는 지표 (종목 한 번에 하나: AMRAP 라운드, For Time 기록 등)
const resultMetrics = ['time_sec', 'rounds', 'distance_m', 'calories', 'height_cm'];

/// 방식
const metricFormats = ['amrap', 'emom', 'fortime'];

String metricName(String key) => switch (key) {
      'rir' => 'RIR',
      'tempo' => tr('템포'),
      'format' => tr('방식'),
      'time_sec' => tr('시간'),
      'rounds' => tr('라운드'),
      'distance_m' => tr('거리'),
      'calories' => tr('칼로리'),
      'height_cm' => tr('높이'),
      'weight' => tr('무게'),
      'pct' => '%1RM',
      'rpe' => 'RPE',
      'rest' => tr('휴식'),
      _ => key,
    };

/// 지표 설명 (추가 메뉴에 보여 줌)
String metricHelp(String key) => switch (key) {
      'rir' => tr('실패까지 남길 횟수. RIR 2 = RPE 8 로 보고 1RM 기준 무게를 추천해요'),
      'tempo' => tr('내리기-멈춤-올리기-멈춤 초. 예) 3-1-1-0'),
      'format' => tr('AMRAP(정해진 시간 동안 최대) · EMOM(매분 시작) · For Time(최대한 빨리)'),
      'time_sec' => tr('제한 시간·목표 시간. 예) 10:00, 12분'),
      'rounds' => tr('라운드 수'),
      'distance_m' => tr('로잉·러닝·스키 등 거리 (m)'),
      'calories' => tr('로잉·바이크 등 칼로리 (kcal)'),
      'height_cm' => tr('박스 점프 등 높이 (cm)'),
      'weight' => tr('무게 칸 숨기기 (맨몸·시간 운동 등)'),
      'pct' => tr('%1RM 칸 숨기기'),
      'rpe' => tr('RPE 칸 숨기기 (RIR만 쓸 때 등)'),
      'rest' => tr('휴식 칸 숨기기'),
      _ => '',
    };

String formatName(String? f) => switch (f) {
      'amrap' => 'AMRAP',
      'emom' => 'EMOM',
      'fortime' => 'For Time',
      _ => '',
    };

/// "600" → "10:00"
String fmtSecClock(num? sec) {
  if (sec == null) return '';
  final s = sec.round();
  final m = s ~/ 60, r = s % 60;
  return '$m:${r.toString().padLeft(2, '0')}';
}

/// "10", "10:00", "1:30", "90초", "12분" → 초
int? parseClock(String text) {
  final t = text.trim().replaceAll(' ', '');
  if (t.isEmpty) return null;
  final mmss = RegExp(r'^(\d+):(\d{1,2})$').firstMatch(t);
  if (mmss != null) return int.parse(mmss.group(1)!) * 60 + int.parse(mmss.group(2)!);
  final sec = RegExp(r'^(\d+)(초|s)$').firstMatch(t); // i18n-ignore
  if (sec != null) return int.parse(sec.group(1)!);
  final min = RegExp(r'^(\d+(?:\.\d+)?)(분|m|min)?$').firstMatch(t); // i18n-ignore
  if (min != null) return (double.parse(min.group(1)!) * 60).round();
  return null;
}

/// 입력칸 글자 → 저장 값
Object? parseMetric(String key, String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  return switch (key) {
    'tempo' => t.length > 20 ? t.substring(0, 20) : t,
    'format' => metricFormats.contains(t) ? t : null,
    'time_sec' => parseClock(t),
    'rounds' || 'calories' => int.tryParse(t),
    _ => double.tryParse(t.replaceAll(',', '.')),
  };
}

/// 저장 값 → 입력칸 글자
String metricInputText(String key, Object? v) {
  if (v == null) return '';
  return switch (key) {
    'time_sec' => fmtSecClock(v as num),
    'tempo' || 'format' => v.toString(),
    _ => v is num ? fmtNum(v.toDouble()) : v.toString(),
  };
}

/// 요약에 쓰는 글자: "RIR 2", "템포 3-1-1-0", "AMRAP", "10분", "5라운드", "500m", "20kcal", "60cm"
String metricText(String key, Object? v) {
  if (v == null) return '';
  return switch (key) {
    'rir' => 'RIR ${fmtNum((v as num).toDouble())}',
    'tempo' => tr('템포 {0}', [v]),
    'format' => formatName(v as String?),
    'time_sec' => (v as num) % 60 == 0 ? tr('{0}분', [v ~/ 60]) : fmtSecClock(v),
    'rounds' => tr('{0}라운드', [v]),
    'distance_m' => '${fmtNum((v as num).toDouble())}m',
    'calories' => '${v}kcal',
    'height_cm' => '${fmtNum((v as num).toDouble())}cm',
    _ => v.toString(),
  };
}

/// 입력칸 단위 글자
String metricUnit(String key) => switch (key) {
      'time_sec' => tr('분:초'),
      'distance_m' => 'm',
      'calories' => 'kcal',
      'height_cm' => 'cm',
      _ => '',
    };

/// RIR → RPE (RIR 2 = RPE 8). 무게 추천은 RPE 차트로 계산
double? rirToRpe(double? rir) => rir == null ? null : (10 - rir).clamp(6.0, 10.0).toDouble();

/// 처방 RPE: 적힌 RPE 우선, 없으면 RIR 로
double? effectiveRpe(double? rpe, double? rir) => rpe ?? rirToRpe(rir);
