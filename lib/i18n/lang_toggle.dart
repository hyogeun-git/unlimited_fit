import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'i18n.dart';

/// 오른쪽 위 KOR / ENG 전환 버튼
class LangToggle extends StatelessWidget {
  const LangToggle({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLang>(
      valueListenable: I18n.lang,
      builder: (context, lang, _) => Semantics(
        label: 'Language',
        child: Container(
          height: 30,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: AppColors.textMuted.withValues(alpha: 0.5)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _seg('KOR', lang == AppLang.ko, () => I18n.set(AppLang.ko)),
              _seg('ENG', lang == AppLang.en, () => I18n.set(AppLang.en)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _seg(String text, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.neon : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            color: selected ? AppColors.onNeon : AppColors.textMuted,
          ),
        ),
      ),
    );
  }
}
