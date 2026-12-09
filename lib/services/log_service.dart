import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/workout_log.dart';
import 'busy.dart';
import '../i18n/i18n.dart';

/// 애슬릿 실제 운동 기록 / 메모
class LogService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;
  static String get _now => DateTime.now().toUtc().toIso8601String();

  /// {종목 id: {세트 번호: 기록}}
  static Future<Map<String, Map<int, SetLog>>> setLogs(
      List<String> exerciseIds) async {
    if (exerciseIds.isEmpty) return {};
    final rows = await _db
        .from('workout_logs')
        .select(
            'exercise_id, set_no, done, actual_weight, actual_reps, actual_rpe, note')
        .inFilter('exercise_id', exerciseIds);
    final result = <String, Map<int, SetLog>>{};
    for (final r in rows) {
      final log = SetLog.fromMap(r);
      result.putIfAbsent(r['exercise_id'] as String, () => {})[log.setNo] = log;
    }
    return result;
  }

  static Future<void> saveSet(String exerciseId, SetLog log) async {
    await _db.from('workout_logs').upsert(
      {
        'exercise_id': exerciseId,
        'athlete_id': _uid,
        'set_no': log.setNo,
        'done': log.done,
        'actual_weight': log.weight,
        'actual_reps': log.reps,
        'actual_rpe': log.rpe,
        'note': log.note.trim().isEmpty ? null : log.note.trim(),
        'updated_at': _now,
      },
      onConflict: 'exercise_id,set_no',
    );
  }

  static Future<void> deleteSet(String exerciseId, int setNo) async {
    return Busy.run<void>(() async {
      await _db
          .from('workout_logs')
          .delete()
          .eq('exercise_id', exerciseId)
          .eq('set_no', setNo);
    }, tr('삭제 중…'));
  }

  /// {종목 id: 메모}
  static Future<Map<String, ExerciseNote>> exerciseNotes(
      List<String> exerciseIds) async {
    if (exerciseIds.isEmpty) return {};
    final rows = await _db
        .from('exercise_notes')
        .select('exercise_id, actual_name, note, results')
        .inFilter('exercise_id', exerciseIds);
    return {
      for (final r in rows) r['exercise_id'] as String: ExerciseNote.fromMap(r)
    };
  }

  static Future<void> saveExerciseNote(String exerciseId, ExerciseNote n) async {
    return Busy.run<void>(() async {
      if (n.isEmpty) {
        await _db.from('exercise_notes').delete().eq('exercise_id', exerciseId);
        return;
      }
      await _db.from('exercise_notes').upsert(
        {
          'exercise_id': exerciseId,
          'athlete_id': _uid,
          'actual_name': n.actualName.trim().isEmpty ? null : n.actualName.trim(),
          'note': n.note.trim().isEmpty ? null : n.note.trim(),
          'results': n.results.isEmpty ? null : n.results,
          'updated_at': _now,
        },
        onConflict: 'exercise_id',
      );
    }, tr('저장 중…'));
  }

  /// {일차 id: 메모}
  static Future<Map<String, DayNote>> dayNotes(List<String> dayIds) async {
    if (dayIds.isEmpty) return {};
    final rows = await _db
        .from('day_notes')
        .select('day_id, note, session_rpe')
        .inFilter('day_id', dayIds);
    return {for (final r in rows) r['day_id'] as String: DayNote.fromMap(r)};
  }

  static Future<void> saveDayNote(String dayId, DayNote n) async {
    return Busy.run<void>(() async {
      if (n.isEmpty) {
        await _db.from('day_notes').delete().eq('day_id', dayId);
        return;
      }
      await _db.from('day_notes').upsert(
        {
          'day_id': dayId,
          'athlete_id': _uid,
          'note': n.note.trim().isEmpty ? null : n.note.trim(),
          'session_rpe': n.sessionRpe,
          'updated_at': _now,
        },
        onConflict: 'day_id',
      );
    }, tr('저장 중…'));
  }
}
