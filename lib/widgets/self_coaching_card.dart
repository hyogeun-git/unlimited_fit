import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../models/coaching.dart';
import '../screens/coach/coach_athlete_detail_screen.dart';
import '../services/coaching_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import 'neon_widgets.dart';

/// 애슬릿 > 프로그램 탭 위: 셀프 코칭 (코치 = 나) 시작 / 내 프로그램 짜기
class SelfCoachingCard extends StatefulWidget {
  const SelfCoachingCard({super.key, this.onChanged});

  /// 셀프 코칭을 시작했거나 프로그램을 짜고 돌아왔을 때 (목록 새로고침용)
  final VoidCallback? onChanged;

  @override
  State<SelfCoachingCard> createState() => _SelfCoachingCardState();
}

class _SelfCoachingCardState extends State<SelfCoachingCard> {
  CoachingLink? _link;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await CoachingService.selfLink();
      if (mounted) setState(() => _link = l);
    } catch (_) {
      // SQL v24 실행 전이면 카드를 숨겨요
    }
    if (mounted) setState(() => _loaded = true);
  }

  bool get _active => _link?.isActive ?? false;

  Future<void> _start() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('셀프 코칭 시작')),
        content: SizedBox(
          width: 420,
          child: Text(tr('코치 없이 내가 나의 코치가 돼요.\n\n• 코치용 프로그램 편집기로 내 프로그램을 직접 짜요 (PC 표 편집도 돼요)\n• 운동 기록·영상·성장 리포트는 그대로 써요\n• 다른 코치에게 코칭을 받는 중이어도 같이 쓸 수 있어요\n• 커뮤니티에는 공개되지 않아요')),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: Text(tr('시작하기'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final l = await CoachingService.startSelf();
      if (!mounted) return;
      setState(() => _link = l);
      widget.onChanged?.call();
      await _openEditor();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _openEditor() async {
    final l = _link;
    if (l == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CoachAthleteDetailScreen(link: l),
    ));
    await _load();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: MaxWidth(
        child: DarkCard(
          onTap: _active ? _openEditor : _start,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(_active ? Icons.edit_note_rounded : Icons.self_improvement_rounded,
                  color: AppColors.neon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_active ? tr('셀프 코칭 중') : tr('혼자 운동하나요?'),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                        _active
                            ? tr('내 프로그램을 짜고 고칠 수 있어요')
                            : tr('셀프 코칭: 내가 나의 코치가 돼서 프로그램을 직접 짜요'),
                        style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _active ? _openEditor : _start,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.neon,
                  foregroundColor: AppColors.onNeon,
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(_active ? tr('내 프로그램 짜기') : tr('시작')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
