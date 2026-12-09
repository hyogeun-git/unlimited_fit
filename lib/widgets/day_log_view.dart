import 'package:flutter/material.dart';

import '../models/program.dart';
import '../models/workout_log.dart';
import '../services/log_service.dart';
import '../services/video_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import 'exercise_log_card.dart';
import '../i18n/i18n.dart';
import 'motion.dart';

/// 하루치 운동 기록 화면 (오늘 운동 탭 / 날짜 지정 기록 화면 공용)
/// 진행률 + 종목별 기록 카드 + 오늘 운동 메모
/// 부모 ListView 안에 넣어서 쓰는 위젯 (스크롤 없음)
class DayLogView extends StatefulWidget {
  const DayLogView({super.key, required this.program, required this.day});

  final Program program;
  final ProgramDay day;

  @override
  State<DayLogView> createState() => _DayLogViewState();
}

class _DayLogViewState extends State<DayLogView> {
  Map<String, Map<int, SetLog>>? _logs;
  Map<String, ExerciseNote> _notes = {};
  Map<String, List<VideoItem>> _videos = {};
  DayNote _dayNote = DayNote();
  Object? _error;

  /// 종목별 (완료, 전체)
  final Map<String, (int, int)> _progress = {};

  ProgramDay get day => widget.day;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _logs = null;
    });
    try {
      final ids = day.exercises.map((e) => e.id!).toList();
      final logs = await LogService.setLogs(ids);
      final notes = await LogService.exerciseNotes(ids);
      final videos = await VideoService.forExercises(ids);
      final dayNotes = await LogService.dayNotes([day.id!]);
      if (!mounted) return;
      final byExercise = <String, List<VideoItem>>{};
      for (final v in videos) {
        byExercise.putIfAbsent(v.exerciseId ?? '', () => []).add(v);
      }
      setState(() {
        _logs = logs;
        _notes = notes;
        _videos = byExercise;
        _dayNote = dayNotes[day.id!] ?? DayNote();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _onProgress(String exerciseId, int done, int total) {
    final old = _progress[exerciseId];
    if (old != null && old.$1 == done && old.$2 == total) return;
    setState(() => _progress[exerciseId] = (done, total));
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return ErrorRetry(error: _error!, onRetry: _load);
    final logs = _logs;
    if (logs == null) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: InfinityLoader()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _progressBar(),
        Padding(
          padding: EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text(
            tr('빈칸은 계획 값이에요. 실제로 한 무게·횟수·RPE를 적고 ✓를 눌러 주세요.\n그대로 했다면 ✓만 눌러도 계획 값으로 기록돼요.\n세트 번호를 길게 누르면 그 세트 기록을 지울 수 있어요.'),
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ),
        for (var i = 0; i < day.exercises.length; i++)
          ExerciseLogCard(
            key: ValueKey('${day.id}-${day.exercises[i].id}'),
            exercise: day.exercises[i],
            label: exerciseLabels(day.exercises)[i],
            programId: widget.program.id!,
            coachId: widget.program.coachId,
            initialLogs: logs[day.exercises[i].id] ?? {},
            initialNote: _notes[day.exercises[i].id] ?? ExerciseNote(),
            initialVideos: _videos[day.exercises[i].id] ?? const [],
            onProgress: (d, t) => _onProgress(day.exercises[i].id!, d, t),
          ),
        DayNoteCard(
          key: ValueKey('note-${day.id}'),
          dayId: day.id!,
          initial: _dayNote,
        ),
      ],
    );
  }

  Widget _progressBar() {
    var done = 0;
    var total = 0;
    for (final e in day.exercises) {
      final p = _progress[e.id];
      done += p?.$1 ?? 0;
      total += p?.$2 ?? (e.sets ?? 1);
    }
    final ratio = total == 0 ? 0.0 : done / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(tr('{0} / {1} 세트 완료', [done, total]),
              style: TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              color: AppColors.neon,
              backgroundColor: AppColors.surface,
            ),
          ),
        ],
      ),
    );
  }
}
