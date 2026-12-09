import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../models/program.dart';
import '../theme/app_colors.dart';

/// ★ 평점 (후기 수) · ✔ 인증 코치
class TrustBadges extends StatelessWidget {
  const TrustBadges({
    super.key,
    this.ratingAvg,
    this.ratingCount = 0,
    this.verified = false,
    this.center = false,
  });

  final double? ratingAvg;
  final int ratingCount;
  final bool verified;
  final bool center;

  @override
  Widget build(BuildContext context) {
    if (ratingCount == 0 && !verified) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        alignment: center ? WrapAlignment.center : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (ratingCount > 0)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.star_rounded, size: 17, color: Color(0xFFFFC94D)),
                const SizedBox(width: 2),
                Text(fmtNum(ratingAvg),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(' ($ratingCount)',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ],
            ),
          if (verified) const VerifiedBadge(),
        ],
      ),
    );
  }
}

class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.neon.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.neon),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.verified_rounded, size: 14, color: AppColors.neon),
          const SizedBox(width: 3),
          Text(tr('인증 코치'),
              style: TextStyle(
                  color: AppColors.neon, fontSize: 11, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

/// 별 5개 (읽기 전용 / 고르기)
class StarRating extends StatelessWidget {
  const StarRating({super.key, required this.value, this.onChanged, this.size = 18});

  final int value;
  final ValueChanged<int>? onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          GestureDetector(
            onTap: onChanged == null ? null : () => onChanged!(i),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: onChanged == null ? 0 : 3),
              child: Icon(
                i <= value ? Icons.star_rounded : Icons.star_outline_rounded,
                size: size,
                color: const Color(0xFFFFC94D),
              ),
            ),
          ),
      ],
    );
  }
}
