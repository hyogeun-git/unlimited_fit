import 'package:flutter/material.dart';

import '../../models/program.dart';
import '../../services/program_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/coach_program_list.dart'
    show ProgramStatusChip, deleteProgramForMe;
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import 'day_log_screen.dart';
import '../../i18n/i18n.dart';
import '../../widgets/self_coaching_card.dart';
import '../../widgets/motion.dart';

/// 애슬릿 > 프로그램 탭: 받은 프로그램 전체 보기 (주차별)
class AthleteProgramTab extends StatefulWidget {
  const AthleteProgramTab({super.key});

  @override
  State<AthleteProgramTab> createState() => _AthleteProgramTabState();
}

class _AthleteProgramTabState extends State<AthleteProgramTab> {
  late Future<(List<Program>, Set<String>)> _future = _fetch();
  String? _selectedId;
  bool _showHidden = false;

  Future<(List<Program>, Set<String>)> _fetch() async {
    final programs = await ProgramService.listForAthlete();
    final hidden = await ProgramService.hiddenIds();
    return (programs, hidden);
  }

  Future<void> _reload() async {
    setState(() => _future = _fetch());
    await _future;
  }

  /// 끝난 프로그램 / 끝난 코칭만 삭제 가능 (진행 중이면 숨기기 안내)
  Future<void> _delete(Program p) async {
    bool can = false;
    try {
      can = await ProgramService.canDeleteForMe(p.id!);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
      return;
    }
    if (!mounted) return;
    if (!can) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(tr('진행 중이거나 예정인 프로그램은 프로그램이 끝나거나 코칭이 종료된 뒤에 지울 수 있어요.')),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: tr('숨기기'), onPressed: () => _setHidden(p, true)),
        ));
      return;
    }
    if (await deleteProgramForMe(context, p, isCoach: false)) {
      _selectedId = null;
      _reload();
    }
  }

  Future<void> _setHidden(Program p, bool hidden) async {
    try {
      await ProgramService.setHidden(p.id!, hidden);
      if (!mounted) return;
      showMessage(
          context,
          hidden
              ? tr('"{0}"을(를) 숨겼어요. 오늘 운동에도 안 보여요.', [p.title])
              : tr('"{0}" 숨김을 풀었어요.', [p.title]));
      if (hidden) _selectedId = null;
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, tr('처리하지 못했어요: {0}', [e]));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // 셀프 코칭 (코치 = 나)
        SelfCoachingCard(onChanged: _reload),
        Expanded(child: _programs(context)),
      ],
    );
  }

  Widget _programs(BuildContext context) {
    return FutureBuilder<(List<Program>, Set<String>)>(
      future: _future,
      builder: (context, snap) {
        // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
          return const LoadingView();
        }
        if (snap.hasError) {
          return ErrorRetry(error: snap.error!, onRetry: _reload);
        }
        final (all, hidden) = snap.data!;
        if (all.isEmpty) {
          return EmptyState(
            icon: Icons.assignment_rounded,
            title: tr('아직 받은 프로그램이 없어요'),
            subtitle: tr('코치가 프로그램을 작성하면 여기에 표시돼요.\n혼자 운동한다면 위의 셀프 코칭으로 직접 짤 수 있어요.'),
          );
        }
        final hiddenCount = all.where((p) => hidden.contains(p.id)).length;
        final programs = _showHidden
            ? all
            : all.where((p) => !hidden.contains(p.id)).toList();
        if (programs.isEmpty) {
          return EmptyState(
            icon: Icons.visibility_off_rounded,
            title: tr('모든 프로그램을 숨겼어요'),
            subtitle: tr('숨긴 프로그램 {0}개', [hiddenCount]),
            action: FilledButton(
              onPressed: () => setState(() => _showHidden = true),
              child: Text(tr('숨긴 프로그램 보기')),
            ),
          );
        }
        final p = programs.firstWhere((x) => x.id == _selectedId,
            orElse: () => programs.first);
        final isHidden = hidden.contains(p.id);
        final current = p.weekDayOf(DateTime.now());

        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (programs.length > 1)
                      DropdownButton<String>(
                        value: p.id,
                        isExpanded: true,
                        items: [
                          for (final x in programs)
                            DropdownMenuItem(
                              value: x.id,
                              child: Text(
                                tr('{0} · {1}{2}', [x.title, x.statusLabel, hidden.contains(x.id) ? tr(' (숨김)') : '']),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (id) => setState(() => _selectedId = id),
                      ),
                    Row(
                      children: [
                        Flexible(
                          child: Text(p.title,
                              style: const TextStyle(
                                  fontSize: 22, fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(width: 8),
                        ProgramStatusChip(p),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                        p.isSelf
                            ? tr('셀프 코칭 · {0} ~ {1} · {2}주 · 주 {3}일 ({4})', [fmtDate(p.startDate), fmtDate(p.endDate), p.weekCount, p.trainingDays.length, p.trainingDays.map(weekdayName).join('·')])
                            : tr('{0} 코치 · {1} ~ {2} · {3}주 · 주 {4}일 ({5})', [p.coachName, fmtDate(p.startDate), fmtDate(p.endDate), p.weekCount, p.trainingDays.length, p.trainingDays.map(weekdayName).join('·')]),
                        style: TextStyle(color: AppColors.textMuted)),
                    const SizedBox(height: 10),
                    // 프로그램 관리: 숨기기 · 삭제를 한 블록에
                    _ProgramActions(
                      hidden: isHidden,
                      onHide: () => _setHidden(p, !isHidden),
                      onDelete: () => _delete(p),
                    ),
                    if (hiddenCount > 0)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(() {
                            _showHidden = !_showHidden;
                            _selectedId = null;
                          }),
                          child: Text(_showHidden
                              ? tr('숨긴 프로그램 빼고 보기')
                              : tr('숨긴 프로그램도 보기 ({0})', [hiddenCount])),
                        ),
                      ),
                    if (p.notes.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(p.notes,
                          style: TextStyle(color: AppColors.neonSoft)),
                    ],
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
                      ..._weekDays(p, w, current),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _weekDays(Program p, int week, (int, int)? current) {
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
    return [
      for (final d in days)
        DarkCard(
          padding: EdgeInsets.zero,
          child: FadeIn(child: ExpansionTile(
            initiallyExpanded:
                current != null && current.$1 == week && current.$2 == d.day,
            shape: const Border(),
            title: Text(
              tr('{0}요일 {1}{2}', [weekdayName(d.day), fmtMonthDay(p.dateOf(week, d.day)), d.title.isNotEmpty ? ' · ${d.title}' : '']),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(tr('{0}종목', [d.exercises.length]),
                style: TextStyle(color: AppColors.textMuted)),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => DayLogScreen(program: p, day: d),
                      ));
                      _reload();
                    },
                    icon: const Icon(Icons.edit_note_rounded),
                    label: Text(tr('이 날 운동 기록하기')),
                  ),
                ),
              ),
              for (final e in d.exercises)
                FadeIn(child: ListTile(
                  dense: true,
                  title: Text(e.name),
                  subtitle: Text(
                    [e.summary, if (e.memo.isNotEmpty) '💬 ${e.memo}']
                        .where((s) => s.isNotEmpty)
                        .join('\n'),
                    style: TextStyle(color: AppColors.neonSoft),
                  ),
                )),
            ],
          )),
        ),
    ];
  }
}

/// 프로그램 관리 블록: [숨기기 | 삭제]
class _ProgramActions extends StatelessWidget {
  const _ProgramActions({
    required this.hidden,
    required this.onHide,
    required this.onDelete,
  });

  final bool hidden;
  final VoidCallback onHide;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    Widget button(IconData icon, String label, Color color, VoidCallback onTap) =>
        Expanded(
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 46,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 19, color: color),
                  const SizedBox(width: 6),
                  Text(label,
                      style: TextStyle(color: color, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.neonSoft.withValues(alpha: 0.25)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            button(hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                hidden ? tr('숨김 해제') : tr('숨기기'), AppColors.neon, onHide),
            Container(
                width: 1,
                height: 26,
                color: AppColors.neonSoft.withValues(alpha: 0.25)),
            button(Icons.delete_outline_rounded, tr('삭제'), AppColors.danger, onDelete),
          ],
        ),
      ),
    );
  }
}
