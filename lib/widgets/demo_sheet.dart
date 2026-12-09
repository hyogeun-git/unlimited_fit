import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/i18n.dart';
import '../screens/video_player_screen.dart';
import '../services/library_service.dart';
import '../theme/app_colors.dart';
import 'neon_widgets.dart';
import 'common.dart';
import 'video_widgets.dart' show canPlayInApp;

/// 시범 영상 · 자세 포인트 보기 (아래에서 올라오는 창)
Future<void> showDemoSheet(BuildContext context, LibraryItem item) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.school_rounded, color: AppColors.neon),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(item.name,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (item.videoPath != null)
                FilledButton.icon(
                  onPressed: () async {
                    try {
                      final url = await LibraryService.videoUrl(item.videoPath!);
                      if (!ctx.mounted) return;
                      if (canPlayInApp) {
                        await Navigator.of(ctx).push(MaterialPageRoute(
                          builder: (_) => VideoPlayerScreen(
                              url: url, title: tr('{0} 시범', [item.name])),
                        ));
                      } else {
                        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                      }
                    } catch (e) {
                      if (ctx.mounted) showMessage(ctx, friendlyError(e));
                    }
                  },
                  icon: const Icon(Icons.play_circle_fill_rounded),
                  label: Text(tr('코치 시범 영상 보기')),
                ),
              if ((item.videoUrl ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri.parse(item.videoUrl!),
                      mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: Text(tr('참고 영상 열기')),
                ),
              ],
              if (item.cues.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(tr('자세 포인트'),
                    style: TextStyle(color: AppColors.neon, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(item.cues, style: const TextStyle(height: 1.5)),
              ],
              if (!item.hasVideo && item.cues.isEmpty)
                Text(tr('아직 등록된 내용이 없어요.'),
                    style: TextStyle(color: AppColors.textMuted)),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 운동 카드 제목 옆 "시범·포인트" 버튼 (코치 라이브러리에 같은 종목이 있을 때만)
class DemoButton extends StatelessWidget {
  const DemoButton({super.key, required this.coachId, required this.exerciseName});

  final String coachId;
  final String exerciseName;

  @override
  Widget build(BuildContext context) {
    if (coachId.isEmpty) return const SizedBox.shrink();
    return FutureBuilder<Map<String, LibraryItem>>(
      future: LibraryService.forCoach(coachId),
      builder: (context, snap) {
        final item = snap.data?[LibraryService.keyOf(exerciseName)];
        if (item == null) return const SizedBox.shrink();
        return TextButton.icon(
          onPressed: () => showDemoSheet(context, item),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          icon: Icon(item.hasVideo ? Icons.smart_display_rounded : Icons.tips_and_updates_rounded,
              size: 18),
          label: Text(tr('시범·포인트'), style: const TextStyle(fontSize: 12)),
        );
      },
    );
  }
}
