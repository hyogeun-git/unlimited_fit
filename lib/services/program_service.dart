import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/program.dart';
import 'busy.dart';
import '../i18n/i18n.dart';

/// 운동 프로그램 / 운동 기록 관련 DB 작업
class ProgramService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;

  static const _names =
      'athlete:profiles!programs_athlete_id_fkey(name), '
      'coach:profiles!programs_coach_id_fkey(name)';
  static const _full = '*, $_names, program_days(*, program_exercises(*))';

  /// 코치: 내가 만든 프로그램 목록 (athleteId를 주면 그 애슬릿 것만)
  static Future<List<Program>> listForCoach({String? athleteId}) async {
    var q = _db
        .from('programs')
        .select('*, $_names, program_days(week, day)') // 기간 계산용
        .eq('coach_id', _uid);
    if (athleteId != null) q = q.eq('athlete_id', athleteId);
    final rows = await q.order('created_at', ascending: false);
    final deleted = await deletedIds();
    return rows
        .map(Program.fromMap)
        .where((p) => !deleted.contains(p.id))
        .toList();
  }

  /// 애슬릿: 내가 받은 프로그램 목록 (최신순, 종목까지 전부)
  static Future<List<Program>> listForAthlete() async {
    final rows = await _db
        .from('programs')
        .select(_full)
        .eq('athlete_id', _uid)
        .order('start_date', ascending: false);
    final deleted = await deletedIds();
    return rows
        .map(Program.fromMap)
        .where((p) => !deleted.contains(p.id))
        .toList();
  }

  /// 프로그램 하나 전체 불러오기
  static Future<Program> fetch(String id) async {
    final row = await _db.from('programs').select(_full).eq('id', id).single();
    return Program.fromMap(row);
  }

  /// 저장 (새 프로그램이면 생성). 지운 종목 id는 deletedExerciseIds로 전달
  static Future<String> save(
    Program p, {
    List<String> deletedExerciseIds = const [],
  }) async {
    return Busy.run<String>(() async {
      final header = {
        'athlete_id': p.athleteId,
        'title': p.title.trim(),
        'start_date': isoDate(p.startDate),
        'training_days': (List.of(p.trainingDays)..sort()),
        'notes': p.notes.trim().isEmpty ? null : p.notes.trim(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      if (p.id == null) {
        final row =
            await _db.from('programs').insert(header).select('id').single();
        p.id = row['id'] as String;
      } else {
        await _db.from('programs').update(header).eq('id', p.id!);
      }

      if (deletedExerciseIds.isNotEmpty) {
        await _db
            .from('program_exercises')
            .delete()
            .inFilter('id', deletedExerciseIds);
      }

      final emptyDays = <ProgramDay>[];
      for (final day in p.days) {
        // 비어 있는 일차는 DB에서 지움
        if (day.isEmpty) {
          if (day.id != null) {
            await _db.from('program_days').delete().eq('id', day.id!);
          }
          emptyDays.add(day);
          continue;
        }

        if (day.id == null) {
          final row = await _db
              .from('program_days')
              .insert({
                'program_id': p.id,
                'week': day.week,
                'day': day.day,
                'title': day.title.trim(),
              })
              .select('id')
              .single();
          day.id = row['id'] as String;
        } else {
          await _db
              .from('program_days')
              .update({'title': day.title.trim()})
              .eq('id', day.id!);
        }

        for (var i = 0; i < day.exercises.length; i++) {
          final ex = day.exercises[i];
          final data = ex.toMap(day.id!, i);
          if (ex.id == null) {
            final row = await _db
                .from('program_exercises')
                .insert(data)
                .select('id')
                .single();
            ex.id = row['id'] as String;
          } else {
            await _db.from('program_exercises').update(data).eq('id', ex.id!);
          }
        }
      }
      p.days.removeWhere(emptyDays.contains);
      return p.id!;
    }, tr('저장 중…'));
  }

  /// 프로그램 삭제. 막히면 이유를 알려줌
  /// (애슬릿 기록이 있으면 DB가 오류로 막고, 종료된 코칭이면 0건 삭제)
  static Future<void> delete(String programId) async {
    return Busy.run<void>(() async {
      final rows =
          await _db.from('programs').delete().eq('id', programId).select('id');
      if (rows.isEmpty) {
        throw Exception(tr('종료된 코칭의 프로그램은 지울 수 없어요. 대신 숨기기를 사용해 주세요.'));
      }
    }, tr('삭제 중…'));
  }

  /// 내가 썼던 종목 이름 (많이 쓴 순) — 종목 자동완성용
  static Future<List<String>> myExerciseNames() async {
    final rows = await _db.from('program_exercises').select('name').limit(3000);
    final count = <String, int>{};
    for (final r in rows) {
      final n = ((r['name'] as String?) ?? '').trim();
      if (n.isNotEmpty) count[n] = (count[n] ?? 0) + 1;
    }
    final list = count.keys.toList()..sort((a, b) => count[b]!.compareTo(count[a]!));
    return list;
  }

  // ───────── 각자 삭제 (끝난 프로그램 / 끝난 코칭) ─────────

  /// 내가 삭제한 프로그램 id (목록에서 빼기)
  static Future<Set<String>> deletedIds() async {
    final rows = await _db
        .from('program_deleted')
        .select('program_id')
        .eq('user_id', _uid);
    return {for (final r in rows) r['program_id'] as String};
  }

  /// 지금 '내 목록에서 삭제'할 수 있는지 (프로그램 종료 · 코칭 종료 · 코치 탈퇴)
  static Future<bool> canDeleteForMe(String programId) async {
    final r = await _db
        .rpc('can_delete_program_for_me', params: {'p_program': programId});
    return r == true;
  }

  /// 내 목록에서 삭제. 상대도 이미 지웠으면 기록·영상까지 완전히 삭제 → true
  static Future<bool> deleteForMe(String programId) async {
    return Busy.run<bool>(() async {
      final r = await _db
          .rpc('delete_program_for_me', params: {'p_program': programId});
      final all = r == 'all';
      if (all) await cleanupOrphanVideos();
      return all;
    }, tr('삭제 중…'));
  }

  /// 완전히 삭제된 프로그램의 영상 파일을 저장소에서 정리 (실패해도 조용히)
  static Future<void> cleanupOrphanVideos() async {
    try {
      final rows = await _db.rpc('orphan_video_paths') as List<dynamic>;
      final paths = rows.map((e) => e as String).toList();
      if (paths.isEmpty) return;
      await _db.storage.from('workout-videos').remove(paths);
      await _db.rpc('clear_orphan_paths');
    } catch (_) {
      // 다음 삭제 때 다시 정리돼요
    }
  }

  // ───────── 숨기기 (나에게만) ─────────

  /// 내가 숨긴 프로그램 id
  static Future<Set<String>> hiddenIds() async {
    final rows = await _db
        .from('program_hidden')
        .select('program_id')
        .eq('user_id', _uid);
    return {for (final r in rows) r['program_id'] as String};
  }

  static Future<void> setHidden(String programId, bool hidden) async {
    return Busy.run<void>(() async {
      if (hidden) {
        await _db.from('program_hidden').upsert(
          {'program_id': programId, 'user_id': _uid},
          onConflict: 'program_id,user_id',
        );
      } else {
        await _db
            .from('program_hidden')
            .delete()
            .eq('program_id', programId)
            .eq('user_id', _uid);
      }
    }, tr('처리 중…'));
  }

  // ───────── 권한 / 기록 잠금 ─────────

  /// 지금 수정할 수 있는지 (코칭 중인 내 프로그램)
  static Future<bool> canEdit(String programId) async {
    final r = await _db.rpc('can_edit_program', params: {'p_program': programId});
    return r == true;
  }

  /// 애슬릿 기록(세트·메모·영상)이 있는 종목 id → 삭제 잠금
  static Future<Set<String>> recordedExerciseIds(String programId) async {
    final r = await _db
        .rpc('recorded_exercise_ids', params: {'p_program': programId});
    return {for (final x in (r as List<dynamic>)) x as String};
  }
}
