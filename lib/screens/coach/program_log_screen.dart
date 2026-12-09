import 'package:flutter/material.dart';

import '../../models/program.dart';
import '../../models/workout_log.dart';
import '../../services/log_service.dart';
import '../../services/program_service.dart';
import '../../services/video_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../video_detail_screen.dart';
import '../../i18n/i18n.dart';
import '../../widgets/motion.dart';
import '../../models/metrics.dart';

/// 코치 > 애슬릿 기록 보기: 계획 vs 실제 (주차·요일별)
class ProgramLogScreen extends StatefulWidget {
  const ProgramLogScreen({super.key, required this.programId});

  final String programId;

  @override
  State<ProgramLogScreen> createState() => _ProgramLogScreenState();
}

class _LogData {
  _LogData(this.program, this.logs, this.notes, this.dayNotes, this.videos);
  final Program program;
  final Map<String, Map<int, SetLog>> logs;
  final Map<String, ExerciseNote> notes;
  final Map<String, DayNote> dayNotes;
  final Map<String, List<VideoItem>> videos;
}

class _ProgramLogScreenState extends State<ProgramLogScreen> {
  late Future<_LogData> _future = _fetch();

  Future<_LogData> _fetch() async {
    final p = await ProgramService.fetch(widget.programId);
    final exIds = [
      for (final d in p.days)
        for (final e in d.exercises) e.id!
    ];
    final dayIds = [for (final d in p.days) d.id!];
    final logs = await LogService.setLogs(exIds);
    final notes = await LogService.exerciseNotes(exIds);
    final dayNotes = await LogService.dayNotes(dayIds);
    final videos = await VideoService.forExercises(exIds);
    final byEx = <String, List<VideoItem>>{};
    for (final v in videos) {
      byEx.putIfAbsent(v.exerciseId ?? '', () => []).add(v);
    }
    return _LogData(p, logs, notes, dayNotes, byEx);
  }

  void _reload() => setState(() => _future = _fetch());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('운동 기록'))),
      body: FutureBuilder<_LogData>(
        future: _future,
        builder: (context, snap) {
          // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const LoadingView();
          }
          if (snap.hasError) {
            return ErrorRetry(error: snap.error!, onRetry: _reload);
          }
          final data = snap.data!;
          final p = data.program;
          final current = p.weekDayOf(DateTime.now());
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                MaxWidth(
                  width: 900,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('${p.athleteName} · ${p.title}',
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w800)),
                      Text(
                          tr('시작 {0} · 주 {1}일 ({2})', [fmtDate(p.startDate), p.trainingDays.length, p.trainingDays.map(weekdayName).join('·')]),
                          style: TextStyle(color: AppColors.textMuted)),
                      for (var w = 1; w <= p.weekCount; w++) ...[
                        SectionTitle(
                          'W$w',
                          trailing: current != null && current.$1 == w
                              ? Text(tr('이번 주'),
                                  style: TextStyle(
                                      color: AppColors.neon,
                                      fontWeight: FontWeight.w700))
                              : null,
                        ),
                        ..._week(data, w),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _week(_LogData data, int week) {
    final p = data.program;
    final days = p.days
        .where((d) => d.week == week && d.exercises.isNotEmpty)
        .toList()
      ..sort((a, b) => a.day.compareTo(b.day));
    if (days.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.all(8),
          child: Text(tr('운동 없음'), style: TextStyle(color: AppColors.textMuted)),
        ),
      ];
    }
    return [for (final d in days) _dayCard(data, d)];
  }

  Widget _dayCard(_LogData data, ProgramDay d) {
    final p = data.program;
    var done = 0;
    var planned = 0;
    for (final e in d.exercises) {
      planned += e.sets ?? 1;
      done += (data.logs[e.id] ?? {}).values.where((l) => l.done).length;
    }
    final note = data.dayNotes[d.id];
    return DarkCard(
      padding: EdgeInsets.zero,
      child: FadeIn(child: ExpansionTile(
        shape: const Border(),
        initiallyExpanded: done > 0,
        title: Text(
          tr('{0}요일 {1}{2}', [weekdayName(d.day), fmtMonthDay(p.dateOf(d.week, d.day)), d.title.isNotEmpty ? ' · ${d.title}' : '']),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          done == 0 ? tr('기록 없음') : tr('완료 {0} / 계획 {1} 세트', [done, planned]),
          style: TextStyle(
              color: done == 0 ? AppColors.textMuted : AppColors.neon),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (note != null && !note.isEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.neon.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                tr('📝 {0}{1}', [note.note, note.sessionRpe != null ? tr('  (전체 RPE {0})', [fmtNum(note.sessionRpe)]) : '']),
              ),
            ),
          for (final e in d.exercises) _exercise(data, e),
        ],
      )),
    );
  }

  Widget _exercise(_LogData data, ProgramExercise e) {
    final logs = (data.logs[e.id] ?? <int, SetLog>{}).values.toList()
      ..sort((a, b) => a.setNo.compareTo(b.setNo));
    final note = data.notes[e.id];
    final videos = data.videos[e.id] ?? const <VideoItem>[];
    final changed = note != null && note.actualName.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(children: [
            TextSpan(
              text: e.name,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                decoration: changed ? TextDecoration.lineThrough : null,
              ),
            ),
            if (changed)
              TextSpan(
                text: '  → ${note!.actualName}',
                style: TextStyle(
                    color: AppColors.neon, fontWeight: FontWeight.w800),
              ),
          ])),
          Text(tr('계획: {0}', [e.summary]),
              style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
          if (logs.isEmpty)
            Text(tr('  기록 없음'),
                style: TextStyle(color: AppColors.textMuted, fontSize: 13))
          else
            for (final l in logs)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
                child: Row(
                  children: [
                    Icon(
                      l.done ? Icons.check_circle_rounded : Icons.circle_outlined,
                      size: 16,
                      color: l.done ? AppColors.neon : AppColors.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(tr('{0}세트  ', [l.setNo])),
                    Expanded(
                      child: Text(
                        l.summary.isEmpty ? '-' : l.summary,
                        style: TextStyle(
                          color: (e.sets ?? 0) < l.setNo
                              ? AppColors.neonSoft
                              : AppColors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          if (note != null && note.results.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 4),
              child: Text(
                tr('🏁 결과: {0}', [
                  [
                    for (final k in resultMetrics)
                      if (note.results[k] != null) '${metricName(k)} ${metricText(k, note.results[k])}'
                  ].join(' · ')
                ]),
                style: TextStyle(color: AppColors.neon, fontWeight: FontWeight.w700),
              ),
            ),
          if (note != null && note.note.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 4),
              child: Text('📝 ${note.note}'),
            ),
          if (videos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < videos.length; i++)
                    ActionChip(
                      avatar: Icon(Icons.play_circle_fill_rounded,
                          color: AppColors.neon),
                      label: Text(tr('{0}{1}{2}', [videos[i].setNo != null ? tr('{0}세트 영상', [videos[i].setNo]) : tr('영상 {0}', [i + 1]), videos[i].feedbackCount > 0 ? tr(' · 피드백 {0}', [videos[i].feedbackCount]) : '', videos[i].coachSeenAt == null ? ' · NEW' : ''])),
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => VideoDetailScreen(
                              video: videos[i], isCoach: true),
                        ));
                        _reload();
                      },
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
