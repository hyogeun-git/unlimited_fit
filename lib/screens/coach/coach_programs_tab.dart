import 'package:flutter/material.dart';

import '../../models/coaching.dart';
import '../../services/coaching_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/coach_program_list.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import 'program_editor_screen.dart';
import '../../i18n/i18n.dart';
import 'exercise_library_screen.dart';

/// 코치 > 프로그램 탭: 내가 만든 전체 프로그램
class CoachProgramsTab extends StatefulWidget {
  const CoachProgramsTab({super.key});

  @override
  State<CoachProgramsTab> createState() => _CoachProgramsTabState();
}

class _CoachProgramsTabState extends State<CoachProgramsTab> {
  final _listKey = GlobalKey<CoachProgramListState>();

  Future<void> _reload() async => _listKey.currentState?.reload();

  /// 새 프로그램: 먼저 애슬릿 고르기
  Future<void> _create() async {
    List<CoachingLink> links;
    try {
      links = (await CoachingService.myLinksAsCoach())
          .where((l) => l.isActive)
          .toList();
    } catch (e) {
      if (mounted) showMessage(context, tr('애슬릿 목록을 불러오지 못했어요: {0}', [e]));
      return;
    }
    if (!mounted) return;
    if (links.isEmpty) {
      showMessage(context, tr('코칭 중인 애슬릿이 없어요. 먼저 신청을 수락해 주세요.'));
      return;
    }
    final picked = await showDialog<CoachingLink>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('누구의 프로그램인가요?')),
        children: [
          for (final l in links)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, l),
              child: Row(children: [
                NameAvatar(l.athleteName, radius: 16, userId: l.athleteId),
                const SizedBox(width: 12),
                Text(l.athleteName),
              ]),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProgramEditorScreen(
        athleteId: picked.athleteId,
        athleteName: picked.athleteName,
      ),
    ));
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'coach-programs-fab',
        onPressed: _create,
        backgroundColor: AppColors.neon,
        foregroundColor: AppColors.onNeon,
        icon: const Icon(Icons.add),
        label: Text(tr('새 프로그램')),
      ),
      body: Column(
        children: [
          // 종목 라이브러리 (시범 영상 · 자세 포인트)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const ExerciseLibraryScreen())),
                icon: const Icon(Icons.school_rounded, size: 18),
                label: Text(tr('종목 라이브러리 (시범 영상·자세 포인트)')),
              ),
            ),
          ),
          Expanded(child: CoachProgramList(key: _listKey)),
        ],
      ),
    );
  }
}
