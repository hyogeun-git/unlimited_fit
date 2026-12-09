import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../models/body.dart';
import '../models/program.dart';
import '../services/body_service.dart';
import '../services/report_service.dart';
import '../theme/app_colors.dart';
import '../widgets/common.dart';
import '../services/units.dart';
import '../widgets/motion.dart';

/// 주간·월간 성장 리포트 (애슬릿 본인 · 담당 코치)
class GrowthReportScreen extends StatefulWidget {
  const GrowthReportScreen({super.key, required this.athleteId, this.athleteName});

  final String athleteId;

  /// 코치가 볼 때 애슬릿 이름 (본인이면 null)
  final String? athleteName;

  @override
  State<GrowthReportScreen> createState() => _GrowthReportScreenState();
}

class _ReportData {
  _ReportData(this.now, this.prev, this.weeks, this.perf, this.from, this.to);
  final PeriodStats now;
  final PeriodStats prev;
  final List<WeekStat> weeks;
  final List<PerfRecord> perf;
  final DateTime from;
  final DateTime to;
}

class _GrowthReportScreenState extends State<GrowthReportScreen> {
  bool _monthly = false;
  late Future<_ReportData> _future = _fetch();

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<_ReportData> _fetch() async {
    final today = _today;
    late DateTime from, pFrom, pTo;
    if (_monthly) {
      from = today.subtract(const Duration(days: 27));
      pTo = from.subtract(const Duration(days: 1));
      pFrom = pTo.subtract(const Duration(days: 27));
    } else {
      from = today.subtract(Duration(days: today.weekday - 1)); // 이번 주 월요일
      pFrom = from.subtract(const Duration(days: 7));
      pTo = today.subtract(const Duration(days: 7)); // 지난주 같은 요일까지
    }
    final results = await Future.wait([
      ReportService.period(widget.athleteId, from, today),
      ReportService.period(widget.athleteId, pFrom, pTo),
      ReportService.weekly(widget.athleteId, 12),
    ]);
    List<PerfRecord> perf = [];
    try {
      perf = await BodyService.perf(widget.athleteId);
    } catch (_) {}
    return _ReportData(results[0] as PeriodStats, results[1] as PeriodStats,
        results[2] as List<WeekStat>, perf, from, today);
  }

  void _setMode(bool monthly) {
    if (monthly == _monthly) return;
    setState(() {
      _monthly = monthly;
      _future = _fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.athleteName == null
            ? tr('성장 리포트')
            : tr('{0}님 성장 리포트', [widget.athleteName])),
      ),
      body: FutureBuilder<_ReportData>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorRetry(
                error: snap.error!, onRetry: () => setState(() => _future = _fetch()));
          }
          final d = snap.data;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              MaxWidth(
                width: 720,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: SegmentedButton<bool>(
                        segments: [
                          ButtonSegment(value: false, label: Text(tr('주간'))),
                          ButtonSegment(value: true, label: Text(tr('월간 (4주)'))),
                        ],
                        selected: {_monthly},
                        onSelectionChanged: (s) => _setMode(s.first),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (d == null)
                      const Padding(
                        padding: EdgeInsets.all(40),
                        child: Center(child: InfinityLoader()),
                      )
                    else
                      ..._body(d),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _body(_ReportData d) {
    final n = d.now;
    final p = d.prev;
    final vs = _monthly ? tr('이전 4주 대비') : tr('지난주 같은 기간 대비');
    final weightDiff = (n.weightStart != null && n.weightEnd != null)
        ? n.weightEnd! - n.weightStart!
        : null;
    return [
      Text('${fmtDate(d.from)} ~ ${fmtDate(d.to)}  ·  $vs',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
      const SizedBox(height: 12),
      // 한 줄 요약
      DarkCard(child: Text(_summary(n, p), style: const TextStyle(height: 1.5))),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth >= 560 ? (c.maxWidth - 16) / 3 : (c.maxWidth - 8) / 2;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _tile(w, Icons.event_available_rounded, tr('운동한 날'), tr('{0}일', [n.sessions]),
                _delta(n.sessions.toDouble(), p.sessions.toDouble(), suffix: tr('일'))),
            _tile(w, Icons.task_alt_rounded, tr('완료 세트'), '${n.doneSets}',
                _delta(n.doneSets.toDouble(), p.doneSets.toDouble())),
            _tile(w, Icons.insights_rounded, tr('수행률'),
                n.adherence == null ? '-' : '${n.adherence!.round()}%',
                n.adherence == null || p.adherence == null
                    ? null
                    : _delta(n.adherence!, p.adherence!, suffix: '%p')),
            _tile(w, Icons.fitness_center_rounded, tr('총 볼륨'), '${_vol(_v(n.volumeKg))}${Units.w}',
                _delta(n.volumeKg, p.volumeKg, suffix: Units.w, percent: true)),
            _tile(w, Icons.speed_rounded, tr('평균 RPE'),
                n.avgRpe == null ? '-' : fmtNum(n.avgRpe),
                n.avgRpe == null || p.avgRpe == null
                    ? null
                    : _delta(n.avgRpe!, p.avgRpe!, goodUp: false)),
            _tile(w, Icons.monitor_weight_rounded, tr('체중 변화'),
                weightDiff == null
                    ? (n.weightEnd == null ? '-' : fmtBody(n.weightEnd))
                    : '${weightDiff >= 0 ? '+' : ''}${fmtBody(weightDiff)}',
                weightDiff == null ? null : ('${fmtBody(n.weightStart, unit: false)} → ${fmtBody(n.weightEnd)}', null)),
            _tile(w, Icons.bedtime_rounded, tr('평균 수면'),
                n.avgSleep == null ? '-' : tr('{0}시간', [fmtNum(n.avgSleep)]),
                n.avgSleep == null || p.avgSleep == null
                    ? null
                    : _delta(n.avgSleep!, p.avgSleep!, suffix: 'h')),
            _tile(w, Icons.mood_rounded, tr('평균 컨디션'),
                n.avgCondition == null ? '-' : '${fmtNum(n.avgCondition)} / 5',
                n.avgCondition == null || p.avgCondition == null
                    ? null
                    : _delta(n.avgCondition!, p.avgCondition!)),
            _tile(w, Icons.edit_calendar_rounded, tr('체크인'), tr('{0}일', [n.checkins]),
                _delta(n.checkins.toDouble(), p.checkins.toDouble(), suffix: tr('일'))),
          ],
        );
      }),
      SectionTitle(tr('1RM 변화')),
      _perfCard(d),
      SectionTitle(tr('최근 12주 추이')),
      _weeksCard(d.weeks),
    ];
  }

  /// 볼륨 kg → 화면 단위 (lb면 바꿔서)
  double _v(double kg) => Units.isLb ? kg / Units.kgPerLb : kg;

  String _vol(double v) => v >= 10000 ? '${fmtNum((v / 100).round() / 10)}k' : fmtNum(v);

  String _summary(PeriodStats n, PeriodStats p) {
    if (n.plannedSets == 0 && n.doneSets == 0) {
      return tr('이 기간에는 계획된 운동이 없었어요.');
    }
    final parts = <String>[
      tr('{0}일 운동하고 {1}세트를 완료했어요.', [n.sessions, n.doneSets]),
    ];
    if (n.adherence != null) {
      parts.add(n.adherence! >= 90
          ? tr('수행률 {0}% — 아주 꾸준해요! 💪', [n.adherence!.round()])
          : n.adherence! >= 70
              ? tr('수행률 {0}% — 잘 따라가고 있어요.', [n.adherence!.round()])
              : tr('수행률 {0}% — 빠진 운동이 있어요. 일정을 다시 맞춰 보세요.', [n.adherence!.round()]));
    }
    if (p.volumeKg > 0 && n.volumeKg > 0) {
      final pct = ((n.volumeKg - p.volumeKg) / p.volumeKg * 100).round();
      if (pct.abs() >= 5) {
        parts.add(pct > 0
            ? tr('볼륨이 {0}% 늘었어요.', [pct])
            : tr('볼륨이 {0}% 줄었어요.', [-pct]));
      }
    }
    return parts.join(' ');
  }

  /// (변화 문구, 좋은 변화인지)
  (String, bool?) _delta(double now, double prev,
      {String suffix = '', bool percent = false, bool goodUp = true}) {
    final diff = now - prev;
    if (diff.abs() < 0.05) return (tr('변화 없음'), null);
    final up = diff > 0;
    String text;
    if (percent && prev > 0) {
      text = '${up ? '▲' : '▼'} ${(diff.abs() / prev * 100).round()}%';
    } else {
      text = '${up ? '▲' : '▼'} ${fmtNum((diff.abs() * 10).round() / 10)}$suffix';
    }
    return (text, up == goodUp);
  }

  Widget _tile(double width, IconData icon, String label, String value, (String, bool?)? delta) {
    final color = delta?.$2 == null
        ? AppColors.textMuted
        : delta!.$2!
            ? AppColors.neon
            : AppColors.warn;
    return SizedBox(
      width: width,
      child: DarkCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: AppColors.neon),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            if (delta != null)
              Text(delta.$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _perfCard(_ReportData d) {
    // 종목별: 기간 시작 전 최고 기록 → 지금까지 최신 기록
    final groups = <String, List<PerfRecord>>{};
    // 실제 1RM과 예상 1RM은 따로
    for (final r in d.perf) {
      groups.putIfAbsent('${r.kind}|${r.groupKey}', () => []).add(r);
    }
    final rows = <Widget>[];
    for (final g in groups.values) {
      g.sort((a, b) => a.recordedOn.compareTo(b.recordedOn));
      final before = g.where((r) => r.recordedOn.isBefore(d.from)).toList();
      final inPeriod = g.where((r) => !r.recordedOn.isBefore(d.from)).toList();
      if (inPeriod.isEmpty) continue;
      final start = before.isEmpty ? null : before.last.valueKg;
      final end = inPeriod.last.valueKg;
      final diff = start == null ? null : end - start;
      final base = g.last.liftKey == 'custom'
          ? g.last.liftName
          : (liftTypeOf(g.last.liftKey)?.name ?? trData(g.last.liftName));
      final name = g.last.isEstimated ? tr('{0} (예상)', [base]) : base;
      rows.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700))),
            Text(start == null ? fmtW(end) : '${fmtW(start, unit: false)} → ${fmtW(end)}'),
            const SizedBox(width: 8),
            SizedBox(
              width: 70,
              child: Text(
                diff == null
                    ? tr('새 기록')
                    : diff == 0
                        ? '-'
                        : '${diff > 0 ? '▲' : '▼'} ${fmtW(diff.abs())}',
                textAlign: TextAlign.end,
                style: TextStyle(
                    color: diff == null || diff > 0 ? AppColors.neon : AppColors.textMuted,
                    fontWeight: FontWeight.w800,
                    fontSize: 12),
              ),
            ),
          ],
        ),
      ));
    }
    return DarkCard(
      child: rows.isEmpty
          ? Text(tr('이 기간에 새 1RM 기록이 없어요.'),
              style: TextStyle(color: AppColors.textMuted))
          : Column(children: rows),
    );
  }

  Widget _weeksCard(List<WeekStat> weeks) {
    if (weeks.isEmpty) {
      return DarkCard(
          child: Text(tr('기록이 아직 없어요.'),
              style: TextStyle(color: AppColors.textMuted)));
    }
    final maxVol = weeks.map((w) => w.volumeKg).fold<double>(0, (a, b) => a > b ? a : b);
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(width: 10, height: 10, color: AppColors.neon),
              const SizedBox(width: 4),
              Text(tr('주간 볼륨'), style: const TextStyle(fontSize: 12)),
              const SizedBox(width: 12),
              Text(tr('막대 아래 % = 수행률'),
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 150,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final w in weeks)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (w.volumeKg > 0)
                            FittedBox(
                              child: Text(_vol(_v(w.volumeKg)),
                                  style: TextStyle(fontSize: 10, color: AppColors.textMuted)),
                            ),
                          Container(
                            height: maxVol == 0 ? 2 : 2 + 100 * w.volumeKg / maxVol,
                            decoration: BoxDecoration(
                              color: w.weekStart == weeks.last.weekStart
                                  ? AppColors.neon
                                  : AppColors.neon.withValues(alpha: 0.45),
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                            ),
                          ),
                          const SizedBox(height: 4),
                          FittedBox(
                            child: Text(
                                w.adherence == null ? '-' : '${w.adherence!.round()}%',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                          ),
                          FittedBox(
                            child: Text(fmtMonthDay(w.weekStart),
                                style: TextStyle(fontSize: 10, color: AppColors.textMuted)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
