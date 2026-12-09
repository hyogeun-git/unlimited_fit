import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/body.dart';
import '../models/program.dart' show isoDate;
import 'busy.dart';
import '../i18n/i18n.dart';

/// 신체 정보 · 퍼포먼스 · 데일리 체크인 · 식단 목표
class BodyService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;
  static String get _now => DateTime.now().toUtc().toIso8601String();

  // ───────── 신체 정보 ─────────

  /// athleteId가 없으면 내 정보
  static Future<AthleteBody> body([String? athleteId]) async {
    final row = await _db
        .from('athlete_body')
        .select()
        .eq('user_id', athleteId ?? _uid)
        .maybeSingle();
    return row == null ? AthleteBody() : AthleteBody.fromMap(row);
  }

  static Future<void> saveBody(AthleteBody b) async {
    return Busy.run<void>(() async {
      await _db.from('athlete_body').upsert(
        {'user_id': _uid, ...b.toMap(), 'updated_at': _now},
        onConflict: 'user_id',
      );
    }, tr('저장 중…'));
  }

  // ───────── 퍼포먼스 ─────────

  /// 전체 기록 (오래된 순)
  static Future<List<PerfRecord>> perf([String? athleteId]) async {
    final rows = await _db
        .from('performance_records')
        .select()
        .eq('athlete_id', athleteId ?? _uid)
        .order('recorded_on')
        .order('created_at');
    return rows.map(PerfRecord.fromMap).toList();
  }

  static Future<void> addPerf({
    required String liftKey,
    required String liftName,
    required double valueKg,
    required DateTime recordedOn,
  }) async {
    return Busy.run<void>(() async {
      await _db.from('performance_records').insert({
        'athlete_id': _uid,
        'lift_key': liftKey,
        'lift_name': liftName.trim(),
        'value_kg': valueKg,
        'recorded_on': isoDate(recordedOn),
      });
    }, tr('추가 중…'));
  }

  /// 실제 1RM 기록 고치기 (예상 1RM은 자동이라 못 고쳐요)
  static Future<void> updatePerf(String id,
      {required double valueKg, required DateTime recordedOn}) async {
    return Busy.run<void>(() async {
      await _db.from('performance_records').update({
        'value_kg': valueKg,
        'recorded_on': isoDate(recordedOn),
      }).eq('id', id);
    }, tr('저장 중…'));
  }

  static Future<void> deletePerf(String id) async {
    return Busy.run<void>(() async {
      await _db.from('performance_records').delete().eq('id', id);
    }, tr('삭제 중…'));
  }

  // ───────── 데일리 체크인 ─────────

  static Future<DailyCheckin?> checkin(DateTime day) async {
    final row = await _db
        .from('daily_checkins')
        .select()
        .eq('athlete_id', _uid)
        .eq('day', isoDate(day))
        .maybeSingle();
    return row == null ? null : DailyCheckin.fromMap(row);
  }

  /// 최근 기록 (최신 순)
  static Future<List<DailyCheckin>> recentCheckins(
      {String? athleteId, int days = 14}) async {
    final from = DateTime.now().subtract(Duration(days: days - 1));
    final rows = await _db
        .from('daily_checkins')
        .select()
        .eq('athlete_id', athleteId ?? _uid)
        .gte('day', isoDate(from))
        .order('day', ascending: false);
    return rows.map(DailyCheckin.fromMap).toList();
  }

  /// 비어 있으면 그 날 기록 삭제
  static Future<void> saveCheckin(DailyCheckin c) async {
    return Busy.run<void>(() async {
      if (c.isEmpty) {
        await _db
            .from('daily_checkins')
            .delete()
            .eq('athlete_id', _uid)
            .eq('day', isoDate(c.day));
        return;
      }
      await _db.from('daily_checkins').upsert(
        {
          'athlete_id': _uid,
          'day': isoDate(c.day),
          'weight_kg': c.weightKg,
          'sleep_hours': c.sleepHours,
          'condition': c.condition,
          'soreness': c.soreness,
          'carbs_g': c.carbsG,
          'protein_g': c.proteinG,
          'fat_g': c.fatG,
          'kcal': c.kcal,
          'memo': c.memo.trim().isEmpty ? null : c.memo.trim(),
          'updated_at': _now,
        },
        onConflict: 'athlete_id,day',
      );
    }, tr('저장 중…'));
  }

  // ───────── 식단 목표 ─────────

  static const _targetSelect =
      '*, coach:profiles!nutrition_targets_coach_id_fkey(name)';

  /// 애슬릿: 내 코치들이 정한 식단 목표 (최근 수정 순)
  static Future<List<NutritionTarget>> myTargets() async {
    final rows = await _db
        .from('nutrition_targets')
        .select(_targetSelect)
        .eq('athlete_id', _uid)
        .order('updated_at', ascending: false);
    return rows.map(NutritionTarget.fromMap).toList();
  }

  /// 코치: 이 애슬릿에게 내가 정한 목표
  static Future<NutritionTarget?> targetFor(String athleteId) async {
    final row = await _db
        .from('nutrition_targets')
        .select(_targetSelect)
        .eq('coach_id', _uid)
        .eq('athlete_id', athleteId)
        .maybeSingle();
    return row == null ? null : NutritionTarget.fromMap(row);
  }

  /// 코치: 목표 저장 (모두 비우면 삭제)
  static Future<void> saveTarget(String athleteId, NutritionTarget t) async {
    return Busy.run<void>(() async {
      if (t.isEmpty) {
        await _db
            .from('nutrition_targets')
            .delete()
            .eq('coach_id', _uid)
            .eq('athlete_id', athleteId);
        return;
      }
      await _db.from('nutrition_targets').upsert(
        {
          'coach_id': _uid,
          'athlete_id': athleteId,
          'carbs_g': t.carbsG,
          'protein_g': t.proteinG,
          'fat_g': t.fatG,
          'kcal': t.kcal,
          'memo': t.memo.trim().isEmpty ? null : t.memo.trim(),
          'updated_at': _now,
        },
        onConflict: 'coach_id,athlete_id',
      );
    }, tr('저장 중…'));
  }

  // ───────── RPE 차이 ─────────

  /// 한 애슬릿의 최근 7일 RPE 차이 (기록 없으면 null)
  static Future<RpeGap?> rpeGap(String athleteId) async {
    final rows = await _db.rpc('athlete_rpe_gap', params: {'p_athlete': athleteId});
    final list = (rows as List).cast<Map<String, dynamic>>();
    if (list.isEmpty) return null;
    final g = RpeGap.fromMap(list.first);
    return g.sets == 0 ? null : g;
  }

  /// 코치: 내 애슬릿 전원 {애슬릿 id: RPE 차이}
  static Future<Map<String, RpeGap>> myAthletesRpeGap() async {
    final rows = await _db.rpc('my_athletes_rpe_gap');
    return {
      for (final r in (rows as List).cast<Map<String, dynamic>>())
        r['athlete_id'] as String: RpeGap.fromMap(r)
    };
  }
}
