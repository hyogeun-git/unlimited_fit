import 'program.dart';
import '../i18n/i18n.dart';
import '../services/units.dart';

double? _d(dynamic v) => v == null ? null : (v as num).toDouble();
int? _i(dynamic v) => v == null ? null : (v as num).toInt();

/// 세트 하나의 실제 기록
class SetLog {
  SetLog({
    required this.setNo,
    this.done = false,
    this.weight,
    this.reps,
    this.rpe,
    this.note = '',
  });

  final int setNo;
  bool done;
  double? weight;
  int? reps;
  double? rpe;
  String note;

  factory SetLog.fromMap(Map<String, dynamic> m) => SetLog(
        setNo: _i(m['set_no'])!,
        done: (m['done'] as bool?) ?? false,
        weight: _d(m['actual_weight']),
        reps: _i(m['actual_reps']),
        rpe: _d(m['actual_rpe']),
        note: (m['note'] as String?) ?? '',
      );

  /// "100kg × 5회 · RPE 8"
  String get summary {
    final parts = <String>[];
    if (weight != null && reps != null) {
      parts.add(tr('{0} × {1}회', [fmtW(weight), reps]));
    } else if (weight != null) {
      parts.add(fmtW(weight));
    } else if (reps != null) {
      parts.add(tr('{0}회', [reps]));
    }
    if (rpe != null) parts.add('RPE ${fmtNum(rpe)}');
    if (note.isNotEmpty) parts.add(note);
    return parts.join(' · ');
  }
}

/// 종목별 애슬릿 메모 (바꿔서 한 종목 이름 포함)
class ExerciseNote {
  ExerciseNote({this.actualName = '', this.note = '', Map<String, dynamic>? results})
      : results = results ?? {};

  String actualName;
  String note;

  /// 종목 결과 (코치가 켠 지표): {"rounds": 7, "time_sec": 512, "distance_m": 2000, ...}
  Map<String, dynamic> results;

  bool get isEmpty => actualName.trim().isEmpty && note.trim().isEmpty && results.isEmpty;

  factory ExerciseNote.fromMap(Map<String, dynamic> m) => ExerciseNote(
        actualName: (m['actual_name'] as String?) ?? '',
        note: (m['note'] as String?) ?? '',
        results: Map<String, dynamic>.from((m['results'] as Map?) ?? const {}),
      );
}

/// 그날 운동 메모
class DayNote {
  DayNote({this.note = '', this.sessionRpe});

  String note;
  double? sessionRpe;

  bool get isEmpty => note.trim().isEmpty && sessionRpe == null;

  factory DayNote.fromMap(Map<String, dynamic> m) => DayNote(
        note: (m['note'] as String?) ?? '',
        sessionRpe: _d(m['session_rpe']),
      );
}
