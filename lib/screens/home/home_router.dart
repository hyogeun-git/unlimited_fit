import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/user_mode.dart';
import '../../services/notification_service.dart';
import '../../theme/app_colors.dart';
import '../complete_profile_screen.dart';
import 'mode_home_screen.dart';
import '../../i18n/i18n.dart';
import '../../widgets/motion.dart';

/// 로그인 후: 프로필을 불러오고 현재 모드에 맞는 홈 화면을 보여줌
class HomeRouter extends StatefulWidget {
  const HomeRouter({super.key});

  @override
  State<HomeRouter> createState() => _HomeRouterState();
}

class _HomeRouterState extends State<HomeRouter> {
  final _db = Supabase.instance.client;
  String? _name;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    Badges.stop();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final uid = _db.auth.currentUser!.id;
      final profile =
          await _db.from('profiles').select().eq('id', uid).maybeSingle();

      if (profile == null) {
        throw Exception(tr('프로필이 없어요. Supabase SQL 설정(setup.sql)을 먼저 실행해 주세요.'));
      }

      // 이메일+비밀번호로 로그인했다면 이미 가입이 끝난 계정
      final meta = _db.auth.currentUser?.userMetadata;
      if (AppSession.passwordLogin && meta?['signup_done'] != true) {
        await _db.auth
            .updateUser(UserAttributes(data: {'signup_done': true}));
      }
      AppSession.passwordLogin = false;

      final saved = UserMode.fromName(profile['last_mode'] as String?);
      final chosen = AppSession.mode.value;
      final effective = chosen ?? saved;
      if (chosen == null) {
        // 앱을 다시 켰을 때: 마지막으로 쓴 모드로
        AppSession.mode.value = saved;
      }
      if (effective != saved) {
        // 로그인 화면에서 고른 모드 저장
        await _saveMode(effective);
      }

      if (!mounted) return;
      setState(() {
        _name = profile['name'] as String?;
        _loading = false;
      });
      Badges.start(); // 알림·메시지 배지 새로고침 시작
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _saveMode(UserMode mode) async {
    try {
      await _db
          .from('profiles')
          .update({'last_mode': mode.name})
          .eq('id', _db.auth.currentUser!.id);
    } catch (_) {
      // 저장 실패해도 화면 전환은 그대로 진행
    }
  }

  void _switchMode() {
    Motion.cascade(const Offset(0, Motion.flyUp)); // 모드 바뀌면 박스들이 아래에서 날아옴
    final current = AppSession.mode.value ?? UserMode.athlete;
    final next =
        current == UserMode.coach ? UserMode.athlete : UserMode.coach;
    AppSession.mode.value = next;
    _saveMode(next);
  }

  /// 가입 완료 → 로그아웃 후 로그인 화면에서 모드를 골라 로그인
  Future<void> _finishSignup() async {
    AppSession.loginEmail = _db.auth.currentUser?.email;
    AppSession.loginNotice.value = tr('가입이 완료됐어요! 모드를 고르고 로그인해 주세요.');
    await _signOut();
  }

  /// 설정에서 이름을 바꿨을 때
  Future<void> _refreshName() async {
    try {
      final row = await _db
          .from('profiles')
          .select('name')
          .eq('id', _db.auth.currentUser!.id)
          .single();
      if (mounted) setState(() => _name = row['name'] as String?);
    } catch (_) {}
  }

  /// 알림에서 다른 모드의 탭으로 이동
  void _goTo(UserMode mode, int tab) {
    AppSession.pendingTab = tab;
    if (AppSession.mode.value != mode) {
      AppSession.mode.value = mode;
      _saveMode(mode);
    }
  }

  Future<void> _signOut() async {
    Badges.stop();
    AppSession.mode.value = null;
    await _db.auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: BrandLoading());
    }
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline,
                    color: AppColors.danger, size: 48),
                const SizedBox(height: 16),
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                FilledButton(
                    onPressed: _loadProfile, child: Text(tr('다시 시도'))),
                TextButton(onPressed: _signOut, child: Text(tr('로그아웃'))),
              ],
            ),
          ),
        ),
      );
    }

    // 이메일 인증만 하고 이름·비밀번호를 아직 안 정한 경우 → 가입 2단계
    final meta = _db.auth.currentUser?.userMetadata;
    if (meta?['signup_done'] != true) {
      return CompleteProfileScreen(onDone: _finishSignup, onCancel: _signOut);
    }

    return ValueListenableBuilder<UserMode?>(
      valueListenable: AppSession.mode,
      builder: (context, mode, _) {
        final m = mode ?? UserMode.athlete;
        final tab = AppSession.pendingTab ?? 0;
        AppSession.pendingTab = null;
        return ModeHomeScreen(
          key: ValueKey(m), // 모드가 바뀌면 탭도 처음으로
          mode: m,
          name: _name ?? '',
          onSwitchMode: _switchMode,
          onSignOut: _signOut,
          onProfileChanged: _refreshName,
          onGoTo: _goTo,
          initialTab: tab,
        );
      },
    );
  }
}
