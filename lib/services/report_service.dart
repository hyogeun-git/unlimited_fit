import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/program.dart';

/// 기간 요약
class PeriodStats {
  PeriodStats({
    this.plannedSets = 0,
    this.doneSets = 0,
    this.adherence,
    this.sessions = 0,
    this.volumeKg = 0,
    this.avgRpe,
    this.weightStart,
    this.weightEnd,
    this.avgSleep,
    this.avgCondition,
    this.checkins = 0,
  });

  final int plannedSets;
  final int doneSets;
  final double? adherence;
  final int sessions;
  final double volumeKg;
  final double? avgRpe;
  final double? weightStart;
  final double? weightEnd;
  final double? avgSleep;
  final double? avgCondition;
  final int checkins;

  static double? _d(Object? v) => v == null ? null : (v as num).toDouble();

  factory PeriodStats.fromMap(Map<String, dynamic> m) => PeriodStats(
        plannedSets: (m['planned_sets'] as num?)?.toInt() ?? 0,
        doneSets: (m['done_sets'] as num?)?.toInt() ?? 0,
        adherence: _d(m['adherence']),
        sessions: (m['sessions'] as num?)?.toInt() ?? 0,
        volumeKg: _d(m['volume_kg']) ?? 0,
        avgRpe: _d(m['avg_rpe']),
        weightStart: _d(m['weight_start']),
        weightEnd: _d(m['weight_end']),
        avgSleep: _d(m['avg_sleep']),
        avgCondition: _d(m['avg_condition']),
        checkins: (m['checkins'] as num?)?.toInt() ?? 0,
      );
}

/// 주별 추이 한 칸
class WeekStat {
  WeekStat(this.weekStart, this.plannedSets, this.doneSets, this.volumeKg, this.sessions);
  final DateTime weekStart;
  final int plannedSets;
  final int doneSets;
  final double volumeKg;
  final int sessions;

  double? get adherence => plannedSets == 0 ? null : 100 * doneSets.clamp(0, plannedSets) / plannedSets;
}

class ReportService {
  static final _db = Supabase.instance.client;

  static Future<PeriodStats> period(String athleteId, DateTime from, DateTime to) async {
    final rows = await _db.rpc('athlete_period_stats', params: {
      'p_athlete': athleteId,
      'p_from': isoDate(from),
      'p_to': isoDate(to),
    }) as List;
    if (rows.isEmpty) return PeriodStats();
    return PeriodStats.fromMap(Map<String, dynamic>.from(rows.first as Map));
  }

  static Future<List<WeekStat>> weekly(String athleteId, int weeks) async {
    final rows = await _db.rpc('athlete_weekly_stats', params: {
      'p_athlete': athleteId,
      'p_weeks': weeks,
      'p_today': isoDate(DateTime.now()),
    }) as List;
    return [
      for (final r in rows)
        WeekStat(
          DateTime.parse((r as Map)['week_start'] as String),
          (r['planned_sets'] as num?)?.toInt() ?? 0,
          (r['done_sets'] as num?)?.toInt() ?? 0,
          (r['volume_kg'] as num?)?.toDouble() ?? 0,
          (r['sessions'] as num?)?.toInt() ?? 0,
        ),
    ];
  }
}
