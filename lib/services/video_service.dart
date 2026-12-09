import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/program.dart';
import 'busy.dart';
import '../i18n/i18n.dart';
import '../config/app_config.dart';

/// 영상 한 건 (애슬릿 운동 영상 또는 코치 피드백)
class VideoItem {
  VideoItem({
    required this.id,
    required this.programId,
    required this.kind,
    required this.uploaderId,
    required this.createdAt,
    this.exerciseId,
    this.athleteId,
    this.coachId,
    this.parentId,
    this.storagePath,
    this.note = '',
    this.coachSeenAt,
    this.athleteName = '',
    this.exerciseName = '',
    this.setNo,
    this.athleteSeenAt,
    this.week,
    this.day,
    this.programStart,
    this.programTitle = '',
    this.plan,
    this.deletedAt,
    this.trimStartMs,
    this.trimEndMs,
    this.expiredAt,
  });

  /// 보관 기간이 지나 영상 파일이 정리된 때 (기록·피드백은 남음)
  final DateTime? expiredAt;
  bool get isExpired => expiredAt != null;

  /// 영상 파일이 정리될 날 (영상이 있을 때만)
  DateTime? get expiresOn => storagePath == null || isExpired
      ? null
      : createdAt.add(const Duration(days: AppConfig.videoRetentionDays));

  final String id;
  final String programId;
  final String kind; // workout / feedback
  final String uploaderId;
  final DateTime createdAt;
  final String? exerciseId;
  final String? athleteId;
  final String? coachId;
  final String? parentId;
  final String? storagePath;
  final String note;
  final DateTime? coachSeenAt;
  final String athleteName;
  final String exerciseName;

  /// 몇 세트 영상인지 (선택 안 했으면 null)
  final int? setNo;

  /// 애슬릿이 이 피드백을 확인한 시각 (피드백 행에서 사용)
  final DateTime? athleteSeenAt;

  /// 운동한 주차·요일, 프로그램 시작일 → 운동 날짜 계산용
  final int? week;
  final int? day;
  final DateTime? programStart;
  final String programTitle;

  /// 코치가 계획한 종목 내용 (세트·횟수·무게 등)
  final ProgramExercise? plan;

  /// 애슬릿이 지운 영상 (피드백은 남음)
  final DateTime? deletedAt;
  bool get isDeleted => deletedAt != null;

  /// 앞뒤 자른 구간 (밀리초, 없으면 전체)
  final int? trimStartMs;
  final int? trimEndMs;
  bool get isTrimmed => trimStartMs != null || trimEndMs != null;

  /// "✂ 0:03 ~ 0:12" (자르지 않았으면 빈 글자)
  String get trimLabel {
    if (!isTrimmed) return '';
    String f(int ms) => '${ms ~/ 60000}:${((ms ~/ 1000) % 60).toString().padLeft(2, '0')}';
    return tr('✂ {0} ~ {1}', [f(trimStartMs ?? 0), trimEndMs == null ? tr('끝') : f(trimEndMs!)]);
  }

  /// 피드백 개수 / 애슬릿이 아직 안 본 피드백 개수 (목록에서 채움)
  int feedbackCount = 0;
  int newFeedbackCount = 0;

  /// 운동 날짜 (프로그램 기준)
  DateTime? get workoutDate =>
      (week != null && day != null && programStart != null)
          ? programDate(programStart!, week!, day!)
          : null;

  /// "W1 월요일 11/23 · 백스쿼트 · 2세트"
  String get contextLabel {
    final parts = <String>[];
    final d = workoutDate;
    if (week != null && day != null) {
      parts.add(tr('W{0} {1}요일{2}', [week, weekdayName(day!), d != null ? ' ${fmtMonthDay(d)}' : '']));
    }
    if (exerciseName.isNotEmpty) parts.add(exerciseName);
    parts.add(setNo != null ? tr('{0}세트', [setNo]) : tr('전체 세트'));
    return parts.join(' · ');
  }

  bool get hasVideo => storagePath != null && expiredAt == null;
  bool get isFeedback => kind == 'feedback';

  factory VideoItem.fromMap(Map<String, dynamic> m) {
    final athlete = m['athlete'] as Map<String, dynamic>?;
    final exercise = m['exercise'] as Map<String, dynamic>?;
    final dayRow = exercise?['day'] as Map<String, dynamic>?;
    final program = m['program'] as Map<String, dynamic>?;
    return VideoItem(
      id: m['id'] as String,
      programId: m['program_id'] as String,
      kind: m['kind'] as String,
      uploaderId: m['uploader_id'] as String,
      createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
      exerciseId: m['exercise_id'] as String?,
      athleteId: m['athlete_id'] as String?,
      coachId: m['coach_id'] as String?,
      parentId: m['parent_id'] as String?,
      storagePath: m['storage_path'] as String?,
      note: (m['note'] as String?) ?? '',
      coachSeenAt: m['coach_seen_at'] == null
          ? null
          : DateTime.parse(m['coach_seen_at'] as String).toLocal(),
      athleteName: (athlete?['name'] as String?) ?? '',
      exerciseName: (exercise?['name'] as String?) ?? '',
      setNo: (m['set_no'] as num?)?.toInt(),
      athleteSeenAt: m['athlete_seen_at'] == null
          ? null
          : DateTime.parse(m['athlete_seen_at'] as String).toLocal(),
      week: (dayRow?['week'] as num?)?.toInt(),
      day: (dayRow?['day'] as num?)?.toInt(),
      programStart: program?['start_date'] == null
          ? null
          : DateTime.parse(program!['start_date'] as String),
      programTitle: (program?['title'] as String?) ?? '',
      plan: exercise == null ? null : ProgramExercise.fromMap(exercise),
      deletedAt: m['deleted_at'] == null
          ? null
          : DateTime.parse(m['deleted_at'] as String).toLocal(),
      trimStartMs: (m['trim_start_ms'] as num?)?.toInt(),
      trimEndMs: (m['trim_end_ms'] as num?)?.toInt(),
      expiredAt: m['expired_at'] == null ? null : DateTime.parse(m['expired_at'] as String).toLocal(),
    );
  }
}

/// 사용자에게 보여줄 오류 (업로드 용량 초과 등)
class VideoException implements Exception {
  VideoException(this.message);
  final String message;
  @override
  String toString() => message;
}

class VideoService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;

  static const bucket = 'workout-videos';
  static const maxBytes = 50 * 1024 * 1024; // 무료 플랜 파일당 50MB

  static const _select = '*, '
      'athlete:profiles!workout_videos_athlete_id_fkey(name), '
      'exercise:program_exercises(id, name, sets, reps, weight_kg, percent_1rm, rpe, rest_sec, memo, set_plan, superset, '
      'day:program_days(week, day)), '
      'program:programs(title, start_date)';

  /// 내가 '나에게서 삭제'한 영상·피드백 id
  static Future<Set<String>> hiddenIds() async {
    final rows = await _db.from('video_hidden').select('video_id').eq('user_id', _uid);
    return {for (final r in rows) r['video_id'] as String};
  }

  /// 숨긴 영상 빼기
  static Future<List<VideoItem>> _visible(List<VideoItem> videos) async {
    if (videos.isEmpty) return videos;
    final hidden = await hiddenIds();
    return videos.where((v) => !hidden.contains(v.id)).toList();
  }

  /// 받은 영상·피드백을 내 화면에서만 삭제 (상대 화면은 그대로)
  static Future<void> hide(VideoItem v) async {
    return Busy.run<void>(() async {
      await _db.from('video_hidden').upsert(
        {'video_id': v.id, 'user_id': _uid},
        onConflict: 'video_id,user_id',
      );
    }, tr('삭제 중…'));
  }

  /// 피드백 개수 채우기 (내가 숨긴 피드백은 빼고)
  static Future<List<VideoItem>> _withFeedbackCounts(
      List<VideoItem> all) async {
    final videos = await _visible(all);
    if (videos.isEmpty) return videos;
    final hidden = await hiddenIds();
    final rows = await _db
        .from('workout_videos')
        .select('id, parent_id, athlete_seen_at')
        .eq('kind', 'feedback')
        .inFilter('parent_id', videos.map((v) => v.id).toList());
    final counts = <String, int>{};
    final unseen = <String, int>{};
    for (final r in rows) {
      if (hidden.contains(r['id'])) continue;
      final p = r['parent_id'] as String;
      counts[p] = (counts[p] ?? 0) + 1;
      if (r['athlete_seen_at'] == null) unseen[p] = (unseen[p] ?? 0) + 1;
    }
    for (final v in videos) {
      v.feedbackCount = counts[v.id] ?? 0;
      v.newFeedbackCount = unseen[v.id] ?? 0;
    }
    return videos;
  }

  /// 애슬릿: 종목들에 올린 내 운동 영상
  static Future<List<VideoItem>> forExercises(List<String> exerciseIds) async {
    if (exerciseIds.isEmpty) return [];
    final rows = await _db
        .from('workout_videos')
        .select(_select)
        .eq('kind', 'workout')
        .inFilter('exercise_id', exerciseIds)
        .order('created_at');
    return _withFeedbackCounts(rows.map(VideoItem.fromMap).toList());
  }

  /// 애슬릿: 내가 올린 모든 운동 영상
  static Future<List<VideoItem>> forAthlete() async {
    final rows = await _db
        .from('workout_videos')
        .select(_select)
        .eq('kind', 'workout')
        .eq('athlete_id', _uid)
        .order('created_at', ascending: false)
        .limit(200);
    return _withFeedbackCounts(rows.map(VideoItem.fromMap).toList());
  }

  /// 코치: 내 애슬릿들이 올린 운동 영상
  static Future<List<VideoItem>> forCoach() async {
    final rows = await _db
        .from('workout_videos')
        .select(_select)
        .eq('kind', 'workout')
        .eq('coach_id', _uid)
        .order('created_at', ascending: false)
        .limit(200);
    return _withFeedbackCounts(rows.map(VideoItem.fromMap).toList());
  }

  /// 영상 하나 (알림에서 열 때)
  static Future<VideoItem> byId(String id) async {
    final row =
        await _db.from('workout_videos').select(_select).eq('id', id).single();
    final list = await _withFeedbackCounts([VideoItem.fromMap(row)]);
    return list.isEmpty ? VideoItem.fromMap(row) : list.first; // 숨긴 영상이어도 알림에서는 열림
  }

  /// 영상에 달린 피드백 (오래된 순)
  static Future<List<VideoItem>> feedbackOf(String videoId) async {
    final rows = await _db
        .from('workout_videos')
        .select(_select)
        .eq('kind', 'feedback')
        .eq('parent_id', videoId)
        .order('created_at');
    return _visible(rows.map(VideoItem.fromMap).toList());
  }

  static String _contentType(XFile f) {
    final mime = f.mimeType;
    if (mime != null && mime.startsWith('video/')) return mime;
    final name = f.name.toLowerCase();
    if (name.endsWith('.mov')) return 'video/quicktime';
    if (name.endsWith('.webm')) return 'video/webm';
    if (name.endsWith('.mkv')) return 'video/x-matroska';
    return 'video/mp4';
  }

  static String _ext(XFile f) {
    final name = f.name;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return 'mp4';
    return name.substring(dot + 1).toLowerCase();
  }

  /// 영상 파일 업로드 + 등록
  /// 애슬릿 운동 영상: kind='workout' / 코치 피드백: kind='feedback', parentId 필수
  static Future<VideoItem> upload({
    XFile? file,
    required String programId,
    String? exerciseId,
    String kind = 'workout',
    String? parentId,
    int? setNo,
    String note = '',
    int? trimStartMs,
    int? trimEndMs,
  }) async {
    return Busy.run<VideoItem>(() async {
      String? path;
      if (file != null) {
        final size = await file.length();
        if (size > maxBytes) {
          throw VideoException(
              tr('영상이 너무 커요 ({0}MB). 50MB 이하로 짧게 잘라서 올려 주세요.', [(size / 1024 / 1024).toStringAsFixed(0)]));
        }
        final bytes = await file.readAsBytes();
        path = '$_uid/${DateTime.now().millisecondsSinceEpoch}.${_ext(file)}';
        await _db.storage.from(bucket).uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: _contentType(file)),
            );
      }
      try {
        final row = await _db
            .from('workout_videos')
            .insert({
              'program_id': programId,
              'exercise_id': exerciseId,
              'kind': kind,
              'parent_id': parentId,
              'storage_path': path,
              'set_no': setNo,
              'note': note.trim().isEmpty ? null : note.trim(),
              'trim_start_ms': file == null ? null : trimStartMs,
              'trim_end_ms': file == null ? null : trimEndMs,
            })
            .select(_select)
            .single();
        return VideoItem.fromMap(row);
      } catch (e) {
        // 등록 실패 → 올린 파일 정리
        if (path != null) {
          try {
            await _db.storage.from(bucket).remove([path]);
          } catch (_) {}
        }
        rethrow;
      }
    }, tr('영상 올리는 중…'));
  }

  /// 재생용 임시 주소 (1시간 유효)
  static Future<String> playUrl(String storagePath) =>
      _db.storage.from(bucket).createSignedUrl(storagePath, 3600);

  /// 코치가 영상을 확인했다고 표시
  static Future<void> markSeen(String videoId) async {
    await _db
        .from('workout_videos')
        .update({'coach_seen_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', videoId)
        .isFilter('coach_seen_at', null);
  }

  /// 애슬릿이 영상에 달린 피드백을 확인했다고 표시
  static Future<void> markFeedbackSeen(String videoId) async {
    await _db
        .from('workout_videos')
        .update({'athlete_seen_at': DateTime.now().toUtc().toIso8601String()})
        .eq('parent_id', videoId)
        .eq('kind', 'feedback')
        .isFilter('athlete_seen_at', null);
  }

  /// 내가 올린 영상/피드백 삭제
  /// 운동 영상은 '삭제된 영상'으로 남기고(코치 피드백 보존) 파일만 지움
  static Future<void> delete(VideoItem v) async {
    return Busy.run<void>(() async {
      final path = await _db.rpc('delete_my_video', params: {'p_video': v.id});
      if (path is String && path.isNotEmpty) {
        try {
          await _db.storage.from(bucket).remove([path]);
        } catch (_) {}
      }
    }, tr('삭제 중…'));
  }

  static bool isMine(VideoItem v) => v.uploaderId == _uid;
}
