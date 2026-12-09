import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../models/program.dart';
import '../services/dashboard_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';

/// 코치 > 애슬릿 탭 맨 위: "오늘 할 일" + 수행률
class CoachTodayPanel extends StatefulWidget {
  const CoachTodayPanel({super.key, required this.rows, required this.onOpen});

  final List<DashboardRow> rows;

  /// 애슬릿 눌렀을 때 (상세 화면 열기)
  final void Function(String athleteId) onOpen;

  @override
  State<CoachTodayPanel> createState() => _CoachTodayPanelState();
}

class _CoachTodayPanelState extends State<CoachTodayPanel> {
  bool _showAdherence = false;

  List<DashboardRow> get rows => widget.rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final todo = rows.where((r) => r.needsAttention).toList()
      ..sort((a, b) => _score(b).compareTo(_score(a)));
    final videos = rows.fold<int>(0, (s, r) => s + r.unseenVideos);
    final missed = rows.where((r) => r.missedDays > 0).length;
    final rpe = rows.where((r) => r.rpeWarning).length;
    final today = rows.where((r) => r.todayPlanned).toList();
    final todayDone = today.where((r) => r.todayDone).length;
    final noCheckin = today.where((r) => !r.checkinToday).length;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DarkCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.checklist_rounded, color: AppColors.neon),
                const SizedBox(width: 8),
                Text(tr('오늘 할 일'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                const Spacer(),
                Text(fmtDate(DateTime.now()),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 12),
            // 요약 숫자
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _stat(Icons.videocam_rounded, tr('안 본 영상'), '$videos',
                    videos > 0 ? AppColors.neon : null),
                _stat(Icons.event_busy_rounded, tr('빠진 운동'), tr('{0}명', [missed]),
                    missed > 0 ? AppColors.warn : null),
                _stat(Icons.local_fire_department_rounded, tr('RPE 경고'), tr('{0}명', [rpe]),
                    rpe > 0 ? AppColors.danger : null),
                _stat(Icons.fitness_center_rounded, tr('오늘 운동 완료'),
                    '$todayDone / ${today.length}', null),
                _stat(Icons.edit_calendar_rounded, tr('체크인 안 함'), tr('{0}명', [noCheckin]),
                    noCheckin > 0 ? AppColors.warn : null),
              ],
            ),
            const SizedBox(height: 12),
            if (todo.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(tr('챙길 일이 없어요. 오늘도 순조로워요 👍'),
                    style: TextStyle(color: AppColors.textMuted)),
              )
            else
              for (final r in todo) _todoRow(r),
            Divider(height: 20, color: AppColors.line),
            InkWell(
              onTap: () => setState(() => _showAdherence = !_showAdherence),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.insights_rounded, size: 18, color: AppColors.neon),
                    const SizedBox(width: 6),
                    Text(tr('프로그램 수행률'),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(width: 6),
                    Text(tr('(계획 세트 중 완료한 세트)'),
                        style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                    const Spacer(),
                    Icon(_showAdherence ? Icons.expand_less : Icons.expand_more,
                        color: AppColors.textMuted),
                  ],
                ),
              ),
            ),
            if (_showAdherence) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Expanded(child: SizedBox()),
                  SizedBox(
                      width: 110,
                      child: Text(tr('최근 7일'),
                          style: TextStyle(color: AppColors.textMuted, fontSize: 12))),
                  SizedBox(
                      width: 56,
                      child: Text(tr('28일'),
                          textAlign: TextAlign.end,
                          style: TextStyle(color: AppColors.textMuted, fontSize: 12))),
                ],
              ),
              for (final r in rows) _adherenceRow(r),
            ],
          ],
        ),
      ),
    );
  }

  /// 급한 순서: RPE 경고 > 빠진 운동 > 안 본 영상 > 체크인
  int _score(DashboardRow r) =>
      (r.rpeWarning ? 1000 : 0) + r.missedDays * 100 + r.unseenVideos * 10 +
      (r.todayPlanned && !r.checkinToday ? 1 : 0);

  Widget _stat(IconData icon, String label, String value, Color? color) {
    final c = color ?? AppColors.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color == null ? AppColors.line : c.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: c),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 12, color: AppColors.textSub)),
          const SizedBox(width: 6),
          Text(value,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: color == null ? AppColors.white : c)),
        ],
      ),
    );
  }

  Widget _todoRow(DashboardRow r) {
    final tags = <(String, Color)>[
      if (r.rpeWarning)
        (tr('RPE {0}', [r.rpeGap! > 0 ? '+${fmtNum(r.rpeGap)}' : fmtNum(r.rpeGap)]), AppColors.danger),
      if (r.missedDays > 0) (tr('빠진 운동 {0}일', [r.missedDays]), AppColors.warn),
      if (r.unseenVideos > 0) (tr('새 영상 {0}', [r.unseenVideos]), AppColors.neon),
      if (r.todayPlanned && !r.checkinToday) (tr('체크인 안 함'), AppColors.warn),
    ];
    return InkWell(
      onTap: () => widget.onOpen(r.athleteId),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            NameAvatar(r.athleteName, radius: 16, userId: r.athleteId),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.athleteName, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final t in tags)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: t.$2),
                          ),
                          child: Text(t.$1,
                              style: TextStyle(
                                  fontSize: 11, color: t.$2, fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (r.todayPlanned)
              Text('${r.todayDoneSets}/${r.todayPlannedSets}',
                  style: TextStyle(
                      color: r.todayDone ? AppColors.neon : AppColors.textMuted,
                      fontWeight: FontWeight.w800)),
            Icon(Icons.chevron_right, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _adherenceRow(DashboardRow r) {
    final p7 = r.adherence7d;
    final p28 = r.adherence28d;
    Color colorOf(double? p) => p == null
        ? AppColors.textMuted
        : p >= 80
            ? AppColors.neon
            : p >= 50
                ? AppColors.warn
                : AppColors.danger;
    return InkWell(
      onTap: () => widget.onOpen(r.athleteId),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
                child: Text(r.athleteName,
                    maxLines: 1, overflow: TextOverflow.ellipsis)),
            SizedBox(
              width: 110,
              child: Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (p7 ?? 0) / 100,
                        minHeight: 7,
                        backgroundColor: AppColors.line,
                        color: colorOf(p7),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 38,
                    child: Text(p7 == null ? '-' : '${p7.round()}%',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                            color: colorOf(p7), fontWeight: FontWeight.w800, fontSize: 12)),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 56,
              child: Text(p28 == null ? '-' : '${p28.round()}%',
                  textAlign: TextAlign.end,
                  style: TextStyle(color: colorOf(p28), fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}
