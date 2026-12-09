import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import 'app_colors.dart';

/// 오른쪽 위 다크 / 라이트 전환 버튼 (☀ / 🌙)
class ThemeToggle extends StatelessWidget {
  const ThemeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppTheme.light,
      builder: (context, light, _) => IconButton(
        tooltip: light ? tr('다크 모드로') : tr('라이트 모드로'),
        onPressed: AppTheme.toggle,
        icon: Icon(
          light ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
          color: light ? AppColors.neon : AppColors.warn,
        ),
      ),
    );
  }
}
