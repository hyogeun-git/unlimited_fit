import 'package:flutter/material.dart';

import '../../models/coaching.dart';
import '../../services/coaching_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/athlete_info_view.dart';
import '../../widgets/coach_program_list.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import 'program_editor_screen.dart';
import '../../i18n/i18n.dart';

/// 코치 > 애슬릿 한 명 상세: 프로그램 목록 / 애슬릿 정보(신체·1RM·식단·체크인)
class CoachAthleteDetailScreen extends StatefulWidget {
  const CoachAthleteDetailScreen({super.key, required this.link});

  final CoachingLink link;

  @override
  State<CoachAthleteDetailScreen> createState() =>
      _CoachAthleteDetailScreenState();
}

class _CoachAthleteDetailScreenState extends State<CoachAthleteDetailScreen>
    with SingleTickerProviderStateMixin {
  final _listKey = GlobalKey<CoachProgramListState>();
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(() {
      if (mounted) setState(() {}); // 탭에 따라 '새 프로그램' 버튼 표시
    });

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _reload() => _listKey.currentState?.reload();

  Future<void> _openEditor({String? programId}) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProgramEditorScreen(
        programId: programId,
        athleteId: widget.link.athleteId,
        athleteName: widget.link.athleteName,
      ),
    ));
    _reload();
  }

  bool get _readOnly => !widget.link.isActive;
  bool get _self => widget.link.isSelf;

  /// 셀프 코칭 끝내기 (사유 없음)
  Future<void> _endSelf() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('셀프 코칭 끝내기')),
        content: Text(tr('셀프 코칭을 끝낼까요?\n만든 프로그램과 운동 기록은 그대로 남고, 언제든 다시 시작할 수 있어요.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(trBoth('종료', 'End'))), // i18n-ignore
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CoachingService.endSelf();
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 코칭 종료: 사유 필수
  Future<void> _endCoaching() async {
    final reasonC = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('코칭 종료')),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('{0}님과의 코칭을 종료할까요?', [widget.link.athleteName])),
              const SizedBox(height: 8),
              Text(
                tr('• 종료 사유는 애슬릿에게 알림으로 전달돼요.\n• 종료 후에는 프로그램을 수정할 수 없고, 애슬릿 기록은 30일 동안만 읽기 전용으로 볼 수 있어요.\n• 애슬릿은 받은 프로그램과 본인 기록을 계속 볼 수 있어요.\n• 결제한 기간이 남아 있다면 요금제의 환불 규정을 안내해 주세요.'),
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonC,
                maxLines: 3,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: tr('종료 사유 (필수)'),
                  hintText: tr('예) 목표 대회 종료 / 일정상 코칭이 어려워졌어요'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, reasonC.text.trim()),
              child: Text(trBoth('종료', 'End'))), // i18n-ignore
        ],
      ),
    );
    reasonC.dispose();
    if (reason == null) return;
    if (reason.isEmpty) {
      if (mounted) showMessage(context, tr('종료 사유를 입력해 주세요.'));
      return;
    }
    try {
      await CoachingService.end(widget.link.id, reason: reason);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _block() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('차단')),
        content: Text(tr('{0}님을 차단할까요?\n신청·메시지·초대 코드를 모두 막아요. 설정에서 풀 수 있어요.', [widget.link.athleteName])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('차단'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CoachingService.block(widget.link.athleteId);
      if (mounted) showMessage(context, tr('차단했어요.'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final until = widget.link.recordsVisibleUntil;
    return Scaffold(
      appBar: AppBar(
        title: Text(_self ? tr('셀프 코칭') : widget.link.athleteName),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'end') _self ? _endSelf() : _endCoaching();
              if (v == 'block') _block();
            },
            itemBuilder: (_) => [
              if (!_readOnly)
                PopupMenuItem(
                    value: 'end',
                    child: Text(_self ? tr('셀프 코칭 끝내기') : tr('코칭 종료'))),
              if (!_self)
                PopupMenuItem(value: 'block', child: Text(tr('차단'))),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: AppColors.neon,
          labelColor: AppColors.neon,
          unselectedLabelColor: AppColors.textMuted,
          tabs: [
            Tab(text: tr('프로그램')),
            Tab(text: _self ? tr('내 정보') : tr('애슬릿 정보')),
          ],
        ),
      ),
      floatingActionButton: (_readOnly || _tabs.index != 0)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openEditor(),
              backgroundColor: AppColors.neon,
              foregroundColor: AppColors.onNeon,
              icon: const Icon(Icons.add),
              label: Text(tr('새 프로그램')),
            ),
      body: Column(
        children: [
          if (_readOnly && _self)
            Container(
              width: double.infinity,
              color: AppColors.surface,
              padding: const EdgeInsets.all(12),
              child: Text(
                tr('끝낸 셀프 코칭이에요. 애슬릿 모드 > 프로그램 탭에서 다시 시작할 수 있어요.'),
                style: TextStyle(color: AppColors.textMuted),
              ),
            )
          else if (_readOnly)
            Container(
              width: double.infinity,
              color: AppColors.surface,
              padding: const EdgeInsets.all(12),
              child: Text(
                tr('종료된 코칭이에요{0}. 프로그램은 수정할 수 없고, 기록은 {1}읽기 전용으로 볼 수 있어요.', [widget.link.endReason.isNotEmpty ? tr(' (사유: {0})', [widget.link.endReason]) : '', until != null ? tr('{0}/{1}까지 ', [until.month, until.day]) : '']),
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                CoachProgramList(
                  key: _listKey,
                  athleteId: widget.link.athleteId,
                  showAthleteName: false,
                  emptyText: tr('아직 프로그램이 없어요'),
                ),
                AthleteInfoView(
                  athleteId: widget.link.athleteId,
                  athleteName: widget.link.athleteName,
                  readOnly: _readOnly,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
