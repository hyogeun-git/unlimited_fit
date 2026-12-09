import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/program.dart';

/// 코치 대시보드 한 줄 (애슬릿 1명)
class DashboardRow {
  DashboardRow({
    required this.athleteId,
    required this.athleteName,
    required this.unseenVideos,
    required this.missedDays,
    required this.todayPlanned,
    required this.todayDoneSets,
    required this.todayPlannedSets,
    required this.checkinToday,
    this.lastCheckin,
    this.adherence7d,
    this.adherence28d,
    this.rpeGap,
    this.rpeSets = 0,
  });

  final String athleteId;
  final String athleteName;
  final int unseenVideos;
  final int missedDays;
  final bool todayPlanned;
  final int todayDoneSets;
  final int todayPlannedSets;
  final bool checkinToday;
  final DateTime? lastCheckin;
  final double? adherence7d;
  final double? adherence28d;
  final double? rpeGap;
  final int rpeSets;

  /// RPE 경고 (최근 7일 세트 3개 이상, 목표보다 +0.5 이상 힘들어함)
  bool get rpeWarning => rpeSets >= 3 && (rpeGap ?? 0) >= 0.5;

  bool get todayDone => todayPlanned && todayDoneSets >= todayPlannedSets && todayPlannedSets > 0;

  /// 코치가 챙길 일이 있는지
  bool get needsAttention =>
      unseenVideos > 0 || missedDays > 0 || rpeWarning || (todayPlanned && !checkinToday);

  static double? _d(Object? v) => v == null ? null : (v as num).toDouble();

  factory DashboardRow.fromMap(Map<String, dynamic> m) => DashboardRow(
        athleteId: m['athlete_id'] as String,
        athleteName: (m['athlete_name'] as String?) ?? '',
        unseenVideos: (m['unseen_videos'] as num?)?.toInt() ?? 0,
        missedDays: (m['missed_days'] as num?)?.toInt() ?? 0,
        todayPlanned: m['today_planned'] == true,
        todayDoneSets: (m['today_done_sets'] as num?)?.toInt() ?? 0,
        todayPlannedSets: (m['today_planned_sets'] as num?)?.toInt() ?? 0,
        checkinToday: m['checkin_today'] == true,
        lastCheckin: m['last_checkin'] == null
            ? null
            : DateTime.parse(m['last_checkin'] as String),
        adherence7d: _d(m['adherence_7d']),
        adherence28d: _d(m['adherence_28d']),
        rpeGap: _d(m['rpe_gap']),
        rpeSets: (m['rpe_sets'] as num?)?.toInt() ?? 0,
      );
}

class DashboardService {
  static final _db = Supabase.instance.client;

  static Future<List<DashboardRow>> load() async {
    final rows = await _db.rpc('coach_dashboard',
        params: {'p_today': isoDate(DateTime.now())}) as List;
    return [for (final r in rows) DashboardRow.fromMap(r as Map<String, dynamic>)];
  }

  /// 기간 수행률 (planned, done, pct) — 애슬릿 본인 또는 담당 코치
  static Future<(int, int, double?)> adherence(String athleteId, DateTime from, DateTime to,
      {String? programId}) async {
    final rows = await _db.rpc('athlete_adherence', params: {
      'p_athlete': athleteId,
      'p_from': isoDate(from),
      'p_to': isoDate(to),
      'p_program': programId,
    }) as List;
    if (rows.isEmpty) return (0, 0, null);
    final m = rows.first as Map<String, dynamic>;
    return (
      (m['planned'] as num?)?.toInt() ?? 0,
      (m['done'] as num?)?.toInt() ?? 0,
      m['pct'] == null ? null : (m['pct'] as num).toDouble(),
    );
  }
}
