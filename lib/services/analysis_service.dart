import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../i18n/i18n.dart';
import '../models/vbt.dart';
import '../models/video_analysis.dart';
import 'busy.dart';

/// 운동 영상 분석 요청 / 결과 불러오기
///  분석 자체는 효근님 PC의 분석 워커(tools/analyzer)가 해요.
class AnalysisService {
  static SupabaseClient get _db => Supabase.instance.client;
  static const bucket = 'video-analyses';

  /// 이 영상의 분석 상태 (요청한 적 없으면 null)
  static Future<VideoAnalysis?> of(String videoId) async {
    final row = await _db.from('video_analyses').select().eq('video_id', videoId).maybeSingle();
    return row == null ? null : VideoAnalysis.fromMap(row);
  }

  /// 분석 요청 (다시 요청하면 새로 계산)
  ///  barX, barY: 원판 가운데 (영상 크기 대비 0~1) / tMs: 그 장면 시간
  static Future<void> request({
    required String videoId,
    required double barX,
    required double barY,
    required int tMs,
    double plateM = 0.45,
    bool wantPose = true,
    double? barR,
    String? exercise,
    String? camera,
    String? track,
    String? scale,
  }) {
    return Busy.run<void>(() async {
      await _db.rpc('request_video_analysis', params: {
        'p_video': videoId,
        'p_bar_x': barX,
        'p_bar_y': barY,
        'p_bar_t_ms': tMs,
        'p_plate_m': plateM,
        'p_want_pose': wantPose,
        if (barR != null) 'p_bar_r': barR,
        if (exercise != null) 'p_exercise': exercise,
        if (camera != null) 'p_camera': camera,
        if (track != null) 'p_track': track,
        if (scale != null) 'p_scale': scale,
      });
    }, tr('분석 요청 중…'));
  }

  /// VBT: 같은 선수·같은 종목의 최근 분석 세트들 (무게 + 렙 속도)
  static Future<List<VelocityPoint>> points(String videoId) async {
    final rows = await _db.rpc('velocity_points', params: {'p_video': videoId}) as List;
    return [for (final r in rows) VelocityPoint.fromMap((r as Map).cast<String, dynamic>())];
  }

  static final Map<String, AnalysisData> _cache = {};

  /// 영상 위에 그릴 좌표 데이터
  static Future<AnalysisData> data(VideoAnalysis a) async {
    final path = a.dataPath;
    if (path == null) throw Exception(tr('분석 결과가 없어요.'));
    final key = '${a.id}:$path:${a.finishedAt}';
    final hit = _cache[key];
    if (hit != null) return hit;
    final bytes = await _db.storage.from(bucket).download(path);
    final d = AnalysisData.fromMap(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
    _cache[key] = d;
    return d;
  }
}
