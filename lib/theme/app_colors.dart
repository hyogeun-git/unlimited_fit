import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 화면 밝기 설정 (다크 / 라이트), 기기에 저장
class AppTheme {
  static const _key = 'app_theme';

  /// true면 라이트 모드
  static final ValueNotifier<bool> light = ValueNotifier(false);

  static bool get isLight => light.value;

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      light.value = p.getString(_key) == 'light';
    } catch (_) {}
  }

  static Future<void> set(bool isLight) async {
    light.value = isLight;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, isLight ? 'light' : 'dark');
    } catch (_) {}
  }

  static void toggle() => set(!isLight);
}

/// 언리미티드 핏 공통 색상 (다크 = 소프트 다크 / 라이트 = 클린 라이트)
/// 화면에서는 항상 AppColors.xxx 로만 색을 써 주세요. (직접 Colors.white 등 X)
class AppColors {
  static bool get _l => AppTheme.isLight;

  /// 화면 배경
  static Color get bg => _l ? const Color(0xFFF4F6F9) : const Color(0xFF16181D);

  /// 카드 · 입력창 · 토글 배경
  static Color get surface => _l ? const Color(0xFFFFFFFF) : const Color(0xFF252932);

  /// 아래 탭 · 옆 패널 같은 넓은 면
  static Color get panel => _l ? const Color(0xFFFFFFFF) : const Color(0xFF1E2128);

  /// 포인트 색 (버튼 · 선택)
  static Color get neon => _l ? const Color(0xFF1677FF) : const Color(0xFF5AB8F0);

  /// 보조 포인트 (슈퍼세트 · 테두리)
  static Color get neonSoft => _l ? const Color(0xFF4C9BFF) : const Color(0xFF8FD0F2);

  /// 포인트 색 위의 글자 (다크: 검정 / 라이트: 흰색)
  static Color get onNeon => _l ? Colors.white : const Color(0xFF0B0D10);

  /// 기본 글자 (이름은 예전 그대로 white)
  static Color get white => _l ? const Color(0xFF141A22) : const Color(0xFFF2F5F8);

  /// 중간 글자
  static Color get textSub => _l ? const Color(0xFF3B4450) : const Color(0xFFC9D1DA);

  /// 흐린 글자
  static Color get textMuted => _l ? const Color(0xFF7A8594) : const Color(0xFF8A96A3);

  /// 구분선 · 옅은 테두리
  static Color get line => _l ? const Color(0x14000000) : const Color(0x1AFFFFFF);

  /// 조금 진한 테두리
  static Color get line2 => _l ? const Color(0x26000000) : const Color(0x3DFFFFFF);

  /// 좋음 · 완료
  static Color get ok => _l ? const Color(0xFF1FA971) : const Color(0xFF3DDC97);

  /// 주의
  static Color get warn => _l ? const Color(0xFFE8941A) : const Color(0xFFFFB74D);

  /// 위험 · 오류
  static Color get danger => _l ? const Color(0xFFE5484D) : const Color(0xFFFF5C6C);
}
