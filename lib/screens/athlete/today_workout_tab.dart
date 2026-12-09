import 'package:flutter/material.dart';

import '../../models/program.dart';
import '../../services/program_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/checkin_card.dart';
import '../../widgets/common.dart';
import '../../widgets/day_log_view.dart';
import '../../i18n/i18n.dart';
import '../report_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/motion.dart';

/// 애슬릿 > 오늘 운동 탭
/// 날짜(주차·요일)에 맞는 운동을 보여주고, 실제로 한 무게·횟수·RPE·메모·영상을 기록
class TodayWorkoutTab extends StatefulWidget {
  const TodayWorkoutTab({super.key});

  @override
  State<TodayWorkoutTab> createState() => _TodayWorkoutTabState();
}

class _TodayWorkoutTabState extends State<TodayWorkoutTab> {
  bool _loading = true;
  Object? _error;
  List<Program> _programs = [];
  int _programIndex = 0;
  int _offset = 0; // 0 = 오늘, -1 = 어제, +1 = 내일
  int _refresh = 0; // 당겨서 새로고침할 때 체크인 카드도 다시 불러오기

  @override
  void initState() {
    super.initState();
    _load();
  }

  Program? get _program =>
      _programs.isEmpty ? null : _programs[_programIndex];

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  DateTime get _date =>
      DateTime(_today.year, _today.month, _today.day + _offset);

  ProgramDay? get _day {
    final p = _program;
    if (p == null) return null;
    final wd = p.weekDayOf(_date);
    if (wd == null) return null;
    return p.findDay(wd.$1, wd.$2);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _refresh++;
    });
    try {
      final all = await ProgramService.listForAthlete();
      final hidden = await ProgramService.hiddenIds();
      final programs = all.where((p) => !hidden.contains(p.id)).toList();
      if (!mounted) return;
      setState(() {
        _programs = programs;
        _programIndex = _pickCurrentProgram(programs);
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  /// 오늘 진행 중인 프로그램을 기본으로
  int _pickCurrentProgram(List<Program> programs) {
    final today = DateTime.now();
    for (var i = 0; i < programs.length; i++) {
      if (programs[i].weekDayOf(today) != null) return i;
    }
    return 0;
  }

  /// 운동이 있는 날짜들 (시작일 이후)
  List<DateTime> _workoutDates(Program p) {
    final dates = [
      for (final d in p.days)
        if (d.exercises.isNotEmpty) p.dateOf(d.week, d.day)
    ].where((d) => !d.isBefore(p.startDate)).toList()
      ..sort();
    return dates;
  }

  /// 다음(또는 이전) 운동 날짜로 이동
  void _jump(bool forward) {
    final p = _program;
    if (p == null) return;
    final dates = _workoutDates(p);
    DateTime? target;
    if (forward) {
      for (final d in dates) {
        if (d.isAfter(_date)) {
          target = d;
          break;
        }
      }
    } else {
      for (final d in dates.reversed) {
        if (d.isBefore(_date)) {
          target = d;
          break;
        }
      }
    }
    if (target == null) return;
    setState(() => _offset = target!.difference(_today).inDays);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingView();
    if (_error != null) return ErrorRetry(error: _error!, onRetry: _load);

    final p = _program;
    if (p == null) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 40),
          children: [
            MaxWidth(child: CheckinCard(key: ValueKey('checkin-$_refresh'))),
            EmptyState(
              icon: Icons.fitness_center_rounded,
              title: tr('아직 받은 프로그램이 없어요'),
              subtitle: tr('커뮤니티 탭에서 코치에게 코칭을 신청하고,\n코치가 프로그램을 작성하면 여기에 표시돼요.\n(숨긴 프로그램은 여기에 나오지 않아요. 프로그램 탭에서 숨김을 풀 수 있어요)'),
            ),
          ],
        ),
      );
    }

    final wd = p.weekDayOf(_date);
    final day = _day;
    final dates = _workoutDates(p);
    final hasNext = dates.any((d) => d.isAfter(_date));
    final hasPrev = dates.any((d) => d.isBefore(_date));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 40),
        children: [
          MaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CheckinCard(key: ValueKey('checkin-$_refresh')),
                const SizedBox(height: 8),
                // 성장 리포트
                DarkCard(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => GrowthReportScreen(
                          athleteId: Supabase.instance.client.auth.currentUser!.id))),
                  child: Row(
                    children: [
                      Icon(Icons.trending_up_rounded, color: AppColors.neon),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(tr('성장 리포트 · 이번 주 / 4주 기록 한눈에'),
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      Icon(Icons.chevron_right, color: AppColors.textMuted),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (_programs.length > 1)
                  DropdownButton<int>(
                    value: _programIndex,
                    isExpanded: true,
                    items: [
                      for (var i = 0; i < _programs.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                              tr('{0} ({1} 코치)', [_programs[i].title, _programs[i].coachLabel])),
                        ),
                    ],
                    onChanged: (i) {
                      if (i == null) return;
                      setState(() => _programIndex = i);
                    },
                  )
                else
                  Text(tr('{0} · {1} 코치', [p.title, p.coachLabel]),
                      style: TextStyle(color: AppColors.textMuted)),
                const SizedBox(height: 8),
                // 날짜 이동
                Row(
                  children: [
                    IconButton(
                        onPressed: () => setState(() => _offset--),
                        icon: const Icon(Icons.chevron_left)),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            _offset == 0
                                ? tr('오늘 {0}', [fmtDate(_date)])
                                : fmtDate(_date),
                            style: const TextStyle(
                                fontSize: 20, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            wd == null
                                ? tr('프로그램 시작 전')
                                : tr('W{0} · {1}요일{2}', [wd.$1, weekdayName(wd.$2), day != null && day.title.isNotEmpty ? ' · ${day.title}' : '']),
                            style: TextStyle(color: AppColors.neonSoft),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                        onPressed: () => setState(() => _offset++),
                        icon: const Icon(Icons.chevron_right)),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 4,
                  children: [
                    if (hasPrev)
                      TextButton.icon(
                        onPressed: () => _jump(false),
                        icon: const Icon(Icons.skip_previous_rounded),
                        label: Text(tr('이전 운동')),
                      ),
                    if (_offset != 0)
                      TextButton(
                        onPressed: () => setState(() => _offset = 0),
                        child: Text(tr('오늘')),
                      ),
                    if (hasNext)
                      TextButton.icon(
                        onPressed: () => _jump(true),
                        icon: const Icon(Icons.skip_next_rounded),
                        label: Text(tr('다음 운동')),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (day == null || day.exercises.isEmpty)
                  EmptyState(
                    icon: Icons.self_improvement_rounded,
                    title: wd == null
                        ? tr('아직 시작 전이에요')
                        : p.isTrainingDay(wd.$2)
                            ? tr('아직 운동이 없어요')
                            : tr('휴식일이에요'),
                    subtitle: wd == null
                        ? tr('시작일: {0}', [fmtDate(p.startDate)])
                        : p.isTrainingDay(wd.$2)
                            ? tr('이 날은 아직 운동이 작성되지 않았어요.')
                            : tr('운동 요일: {0}', [p.trainingDays.map(weekdayName).join('·')]),
                    action: hasNext
                        ? FilledButton.icon(
                            onPressed: () => _jump(true),
                            icon: const Icon(Icons.skip_next_rounded),
                            label: Text(tr('다음 운동 보기')),
                          )
                        : null,
                  )
                else
                  DayLogView(
                    key: ValueKey('day-${day.id}'),
                    program: p,
                    day: day,
                  ),
                if (p.notes.isNotEmpty) ...[
                  SectionTitle(tr('코치 메모')),
                  Text(p.notes,
                      style: TextStyle(color: AppColors.textMuted)),
                ],
                Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Text(
                    tr('다른 날 운동했다면 프로그램 탭에서 그 날을 골라 기록할 수 있어요.'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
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
