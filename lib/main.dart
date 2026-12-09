import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config/supabase_config.dart';
import 'i18n/i18n.dart';
import 'screens/auth_gate.dart';
import 'theme/app_colors.dart';
import 'services/rest_timer.dart';
import 'services/units.dart';
import 'widgets/busy_overlay.dart';
import 'widgets/rest_timer_bar.dart';
import 'widgets/motion.dart';
import 'widgets/intro_splash.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: SupabaseConfig.url,
    anonKey: SupabaseConfig.publishableKey,
  );
  await I18n.load(); // KOR / ENG (기기에 저장된 언어)
  await RestTimer.load(); // 휴식 타이머 설정
  await Units.load(); // 무게 단위 kg / lb
  await AppTheme.load(); // 다크 / 라이트

  runApp(const UnlimitedFitApp());
}

class UnlimitedFitApp extends StatefulWidget {
  const UnlimitedFitApp({super.key});

  @override
  State<UnlimitedFitApp> createState() => _UnlimitedFitAppState();
}

class _UnlimitedFitAppState extends State<UnlimitedFitApp> {
  @override
  void initState() {
    super.initState();
    I18n.lang.addListener(_onLangChanged);
    Units.lb.addListener(_onLangChanged); // 단위가 바뀌어도 전체 다시 그림
    AppTheme.light.addListener(_onLangChanged); // 다크/라이트 바꾸면 전체 다시 그림
  }

  @override
  void dispose() {
    I18n.lang.removeListener(_onLangChanged);
    Units.lb.removeListener(_onLangChanged);
    AppTheme.light.removeListener(_onLangChanged);
    super.dispose();
  }

  /// 언어가 바뀌면 열려 있는 모든 화면을 다시 그림 (입력 중인 내용·화면 위치는 그대로)
  void _onLangChanged() {
    setState(() {});
    void rebuild(Element el) {
      el.markNeedsBuild();
      el.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Unlimited Fit',
      debugShowCheckedModeBanner: false,
      // PC·웹에서도 마우스로 끌어서 옆으로 넘길 수 있게
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      // 추가·삭제·저장 중 로딩 화면 (앱 전체)
      builder: (context, child) => TapTrackerScope(
        child: BusyOverlay(
        child: Stack(
          fit: StackFit.expand,
          children: [
            child ?? const SizedBox(),
            const RestTimerBar(), // 휴식 타이머 (세트 완료하면 아래에 뜸)
          ],
        ),
      ),
      ),
      theme: ThemeData(
        // 다크(소프트 다크) / 라이트(클린 라이트): 오른쪽 위 ☀/🌙 버튼
        brightness: AppTheme.isLight ? Brightness.light : Brightness.dark,
        useMaterial3: true,
        pageTransitionsTheme: appPageTransitions, // 화면 이동: 부드럽게 떠오르기
        scaffoldBackgroundColor: AppColors.bg,
        colorScheme: AppTheme.isLight
            ? ColorScheme.light(
                primary: AppColors.neon,
                onPrimary: AppColors.onNeon,
                secondary: AppColors.neonSoft,
                surface: AppColors.surface,
                onSurface: AppColors.white,
                outline: AppColors.line2,
                outlineVariant: AppColors.line,
                error: AppColors.danger,
              )
            : ColorScheme.dark(
                primary: AppColors.neon,
                onPrimary: AppColors.onNeon,
                secondary: AppColors.neonSoft,
                surface: AppColors.bg,
                onSurface: AppColors.white,
                outline: AppColors.line2,
                outlineVariant: AppColors.line,
                error: AppColors.danger,
              ),
        dividerColor: AppColors.line,
        // 입력 칸: 앱 전체 같은 모양 (살짝 채운 바탕 + 둥근 테두리, 누르면 하늘색)
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: AppColors.bg,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          hintStyle: TextStyle(color: AppColors.textMuted),
          labelStyle: TextStyle(color: AppColors.textMuted),
        ),
        dialogTheme: DialogThemeData(backgroundColor: AppColors.surface),
        bottomSheetTheme: BottomSheetThemeData(backgroundColor: AppColors.surface),
        popupMenuTheme: PopupMenuThemeData(color: AppColors.surface),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: AppColors.white,
          contentTextStyle: TextStyle(color: AppColors.bg),
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: AppColors.bg,
          foregroundColor: AppColors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        // 선택 칩: 밝은 하늘색 + 검은 굵은 글씨 / 선택 안 됨: 어두운 바탕 + 흰 글씨
        chipTheme: ChipThemeData(
          backgroundColor: AppColors.surface,
          selectedColor: AppColors.neon,
          checkmarkColor: AppColors.onNeon,
          // 글자색은 선택 여부에 따라 (선택: 검정 / 안 됨: 흰색)
          labelStyle: TextStyle(
            fontWeight: FontWeight.w600,
            color: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? AppColors.onNeon
                    : states.contains(WidgetState.disabled)
                        ? AppColors.textMuted
                        : AppColors.white),
          ),
          iconTheme: IconThemeData(color: AppColors.neon, size: 18),
          side: WidgetStateBorderSide.resolveWith((states) => BorderSide(
              color: states.contains(WidgetState.selected)
                  ? AppColors.neon
                  : AppColors.textMuted.withValues(alpha: 0.5))),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: AppColors.panel,
          indicatorColor: AppColors.neon.withValues(alpha: 0.25),
          labelTextStyle: WidgetStateProperty.all(
            TextStyle(fontSize: 12, color: AppColors.white),
          ),
        ),
      ),
      home: const IntroSplash(child: AuthGate()), // 켤 때 인트로 애니메이션
    );
  }
}
