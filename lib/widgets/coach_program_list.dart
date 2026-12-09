import 'package:flutter/material.dart';

import '../models/program.dart';
import '../screens/coach/program_editor_screen.dart';
import '../screens/coach/program_log_screen.dart';
import '../services/program_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import 'neon_widgets.dart';
import '../i18n/i18n.dart';
import 'motion.dart';

/// 상태 표시 (예정 / 진행 중 / 종료)
class ProgramStatusChip extends StatelessWidget {
  const ProgramStatusChip(this.program, {super.key});

  final Program program;

  @override
  Widget build(BuildContext context) {
    final label = program.statusLabel;
    final color = label == tr('진행 중')
        ? AppColors.neon
        : label == tr('예정')
            ? AppColors.neonSoft
            : AppColors.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

/// 코치용 프로그램 목록 (숨기기 · 숨긴 프로그램 보기 · 기록 · 편집)
/// 코치 > 프로그램 탭, 애슬릿 상세 화면에서 같이 사용
class CoachProgramList extends StatefulWidget {
  const CoachProgramList({
    super.key,
    this.athleteId,
    this.showAthleteName = true,
    this.emptyText = '작성한 프로그램이 없어요', // i18n-ignore
  });

  /// 특정 애슬릿 것만 (null이면 전체)
  final String? athleteId;
  final bool showAthleteName;
  final String emptyText;

  @override
  State<CoachProgramList> createState() => CoachProgramListState();
}

class CoachProgramListState extends State<CoachProgramList> {
  late Future<(List<Program>, Set<String>)> _future = _fetch();
  bool _showHidden = false;

  Future<(List<Program>, Set<String>)> _fetch() async {
    final programs =
        await ProgramService.listForCoach(athleteId: widget.athleteId);
    final hidden = await ProgramService.hiddenIds();
    return (programs, hidden);
  }

  /// 밖에서 새로고침 (새 프로그램 만든 뒤 등)
  Future<void> reload() async {
    setState(() => _future = _fetch());
    await _future;
  }

  Future<void> _open(Program p) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProgramEditorScreen(
        programId: p.id,
        athleteId: p.athleteId,
        athleteName: p.athleteName,
      ),
    ));
    reload();
  }

  Future<void> _delete(Program p) async {
    // 끝난 프로그램 / 끝난 코칭 → 각자 삭제
    bool forMe = false;
    try {
      forMe = await ProgramService.canDeleteForMe(p.id!);
    } catch (_) {}
    if (!mounted) return;
    if (forMe) {
      if (await deleteProgramForMe(context, p, isCoach: true)) reload();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('프로그램 삭제')),
        content: Text(tr('"{0}"을(를) 삭제할까요?\n삭제하면 되돌릴 수 없어요.\n\n애슬릿이 이미 기록한 프로그램은 지울 수 없어요. 그럴 땐 "숨기기"를 써 주세요.', [p.title])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('삭제'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ProgramService.delete(p.id!);
      if (!mounted) return;
      showMessage(context, tr('"{0}"을(를) 삭제했어요.', [p.title]));
      reload();
    } catch (e) {
      if (!mounted) return;
      // 기록이 있어서 못 지우면 바로 숨길 수 있게
      final msg = friendlyError(e);
      final canHide = e.toString().contains('숨기기'); // i18n-ignore (서버 오류 문구 확인)
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 6),
          action: canHide
              ? SnackBarAction(
                  label: tr('숨기기'), onPressed: () => _setHidden(p, true))
              : null,
        ));
    }
  }

  Future<void> _setHidden(Program p, bool hidden) async {
    try {
      await ProgramService.setHidden(p.id!, hidden);
      if (!mounted) return;
      showMessage(
          context,
          hidden
              ? tr('"{0}"을(를) 숨겼어요. 아래 "숨긴 프로그램 보기"에서 다시 꺼낼 수 있어요.', [p.title])
              : tr('"{0}" 숨김을 풀었어요.', [p.title]));
      reload();
    } catch (e) {
      if (mounted) showMessage(context, tr('처리하지 못했어요: {0}', [e]));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(List<Program>, Set<String>)>(
      future: _future,
      builder: (context, snap) {
        // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
          return const LoadingView();
        }
        if (snap.hasError) {
          return ErrorRetry(error: snap.error!, onRetry: reload);
        }
        final (programs, hidden) = snap.data!;
        final visible = programs.where((p) => !hidden.contains(p.id)).toList();
        final hiddenList =
            programs.where((p) => hidden.contains(p.id)).toList();

        if (programs.isEmpty) {
          return EmptyState(
            icon: Icons.assignment_rounded,
            title: tr(widget.emptyText),
            subtitle: tr('오른쪽 아래 "새 프로그램"으로 만들어 보세요.\nPC 버전에서 작성하면 더 편해요.'),
          );
        }
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (visible.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(tr('보이는 프로그램이 없어요. (모두 숨김 상태)'),
                            style: TextStyle(color: AppColors.textMuted)),
                      ),
                    for (final p in visible) _card(p, isHidden: false),
                    if (hiddenList.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Center(
                        child: TextButton.icon(
                          onPressed: () =>
                              setState(() => _showHidden = !_showHidden),
                          icon: Icon(_showHidden
                              ? Icons.expand_less_rounded
                              : Icons.visibility_off_rounded),
                          label: Text(_showHidden
                              ? tr('숨긴 프로그램 접기')
                              : tr('숨긴 프로그램 보기 ({0})', [hiddenList.length])),
                        ),
                      ),
                      if (_showHidden)
                        for (final p in hiddenList) _card(p, isHidden: true),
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

  Widget _card(Program p, {required bool isHidden}) {
    return Opacity(
      opacity: isHidden ? 0.55 : 1,
      child: DarkCard(
        onTap: () => _open(p),
        child: Row(
          children: [
            if (widget.showAthleteName)
              NameAvatar(p.athleteName, userId: p.athleteId)
            else
              Icon(Icons.assignment_rounded, color: AppColors.neon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(p.title,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 16)),
                      ),
                      const SizedBox(width: 8),
                      ProgramStatusChip(p),
                    ],
                  ),
                  Text(
                    tr('{0}{1} ~ {2} · {3}주', [widget.showAthleteName ? '${p.athleteName} · ' : '', fmtDate(p.startDate), fmtDate(p.endDate), p.weekCount]),
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ProgramLogScreen(programId: p.id!))),
              icon: const Icon(Icons.fact_check_rounded),
              label: Text(tr('기록')),
            ),
            PopupMenuButton<String>(
              tooltip: tr('더보기'),
              onSelected: (v) {
                if (v == 'hide') _setHidden(p, true);
                if (v == 'unhide') _setHidden(p, false);
                if (v == 'edit') _open(p);
                if (v == 'delete') _delete(p);
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'edit', child: Text(tr('편집'))),
                if (isHidden)
                  PopupMenuItem(value: 'unhide', child: Text(tr('숨김 해제')))
                else
                  PopupMenuItem(
                      value: 'hide', child: Text(tr('숨기기 (나에게만)'))),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'delete',
                  child: Text(tr('삭제'), style: TextStyle(color: AppColors.danger)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 끝난 프로그램(또는 끝난 코칭)의 프로그램을 '내 목록에서' 삭제 (코치·애슬릿 공용)
/// 상대도 이미 지웠으면 기록·영상까지 완전히 삭제돼요. 삭제하면 true
Future<bool> deleteProgramForMe(BuildContext context, Program p,
    {required bool isCoach}) async {
  final other = isCoach ? tr('애슬릿({0})', [p.athleteName]) : tr('{0} 코치', [p.coachLabel]);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('프로그램 삭제')),
      content: Text(tr('"{0}"을(를) 내 목록에서 삭제할까요?\n\n· {1} 화면에는 남아 있어요.\n· {2}도 삭제하면 운동 기록·영상까지 완전히 지워져요.\n· 삭제하면 되돌릴 수 없어요.', [p.title, other, other])),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('취소'))),
        FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('삭제'))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    final all = await ProgramService.deleteForMe(p.id!);
    if (context.mounted) {
      showMessage(
          context,
          all
              ? tr('"{0}"을(를) 완전히 삭제했어요.', [p.title])
              : tr('"{0}"을(를) 내 목록에서 삭제했어요.', [p.title]));
    }
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e));
    return false;
  }
}
