import 'package:flutter/material.dart';

import '../models/body.dart';
import '../theme/app_colors.dart';
import '../i18n/i18n.dart';

/// RPE 경고 색: 빨강(너무 힘듦) · 주황(조금 힘듦) · 회색(적당) · 보라(여유)
Color rpeGapColor(RpeGap g) => switch (g.level) {
      2 => AppColors.danger,
      1 => AppColors.warn,
      -1 => const Color(0xFFB39DFF),
      _ => AppColors.textMuted,
    };

/// 애슬릿 목록·상세에 붙는 작은 표시
class RpeGapChip extends StatelessWidget {
  const RpeGapChip(this.gap, {super.key, this.showLabel = true});

  final RpeGap gap;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final c = rpeGapColor(gap);
    return Tooltip(
      message: tr('최근 7일 {0}세트 · 실제 RPE − 목표 RPE 평균 {1}', [gap.sets, gap.gapText]),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.withValues(alpha: 0.6)),
        ),
        child: Text(
          showLabel ? 'RPE ${gap.gapText} · ${gap.label}' : 'RPE ${gap.gapText}',
          style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/// 상세 화면용 설명 카드
class RpeGapCard extends StatelessWidget {
  const RpeGapCard(this.gap, {super.key});

  final RpeGap gap;

  @override
  Widget build(BuildContext context) {
    final c = rpeGapColor(gap);
    final advice = switch (gap.level) {
      2 => tr('목표보다 평균 {0} 힘들게 하고 있어요. 무게나 볼륨을 낮추는 걸 고려해 보세요.', [gap.gapText]),
      1 => tr('목표보다 조금 힘들게 하고 있어요. 컨디션·수면을 같이 확인해 보세요.'),
      -1 => tr('목표보다 여유 있게 하고 있어요. 무게를 올려도 괜찮아 보여요.'),
      _ => tr('목표 RPE와 비슷하게 잘 따라오고 있어요.'),
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(
            gap.level >= 1
                ? Icons.warning_amber_rounded
                : gap.level == -1
                    ? Icons.trending_up_rounded
                    : Icons.check_circle_outline_rounded,
            color: c,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('최근 7일 RPE {0} · {1}', [gap.gapText, gap.label]),
                    style: TextStyle(color: c, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(tr('{0} ({1}세트 기준)', [advice, gap.sets]),
                    style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
