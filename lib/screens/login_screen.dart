import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/user_mode.dart';
import '../theme/app_colors.dart';
import '../widgets/neon_widgets.dart';
import 'auth_gate.dart';
import 'reset_password_screen.dart';
import 'signup_screen.dart';
import '../i18n/i18n.dart';
import '../i18n/lang_toggle.dart';
import '../theme/theme_toggle.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  UserMode _mode = UserMode.coach;
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    AppSession.loginNotice.addListener(_onNotice);
    // 화면이 그려진 뒤 이미 와 있는 안내가 있으면 표시
    WidgetsBinding.instance.addPostFrameCallback((_) => _onNotice());
  }

  /// 가입 완료·비밀번호 변경 등: 이메일 채우고 안내 메시지 표시
  void _onNotice() {
    if (!mounted) return;
    if (AppSession.loginEmail != null) {
      _emailController.text = AppSession.loginEmail!;
      AppSession.loginEmail = null;
    }
    final notice = AppSession.loginNotice.value;
    if (notice == null) return;
    AppSession.loginNotice.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showMessage(context, notice);
    });
  }

  @override
  void dispose() {
    AppSession.loginNotice.removeListener(_onNotice);
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      showMessage(context, tr('이메일과 비밀번호를 입력해 주세요.'));
      return;
    }

    setState(() => _loading = true);
    // 로그인 후 어떤 모드로 들어갈지 먼저 정해 둠
    AppSession.mode.value = _mode;
    AppSession.passwordLogin = true;
    try {
      await Supabase.instance.client.auth.signInWithPassword(
        email: email,
        password: password,
      );
      // 성공하면 AuthGate가 자동으로 홈 화면으로 바꿔 줌
    } catch (e) {
      AppSession.mode.value = null;
      AppSession.passwordLogin = false;
      if (mounted) showMessage(context, authErrorToKorean(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openSignup() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SignupScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final linkStyle = TextStyle(color: AppColors.neon, fontSize: 16);
    return Scaffold(
      body: Stack(
        children: [
          CenteredForm(
        children: [
          const AppLogo(),
          const SizedBox(height: 44),
          ModeToggle(mode: _mode, onChanged: (m) => setState(() => _mode = m)),
          const SizedBox(height: 40),
          NeonField(
            controller: _emailController,
            hint: 'Email',
            icon: Icons.person,
            keyboardType: TextInputType.emailAddress,
          ),
          const SizedBox(height: 18),
          PasswordField(
            controller: _passwordController,
            onSubmitted: (_) => _signIn(),
          ),
          const SizedBox(height: 40),
          NeonButton(text: 'SIGN IN', onPressed: _signIn, loading: _loading),
          const SizedBox(height: 22),
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => ResetPasswordScreen(
                  initialEmail: _emailController.text.trim()),
            )),
            child: Text('Forgot Password?', style: linkStyle),
          ),
          TextButton(
            onPressed: _openSignup,
            child: Text('Create Account', style: linkStyle),
          ),
          const SizedBox(height: 48),
          RichText(
            text: TextSpan(
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 1.5,
                color: AppColors.textMuted,
              ),
              children: [
                TextSpan(text: 'POWERED BY '),
                TextSpan(
                  text: 'UNLIMITED',
                  style: TextStyle(
                    color: AppColors.neon,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (AppConfig.isBeta)
            Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('BETA ${AppConfig.version}',
                  style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                      letterSpacing: 1.5)),
            ),
        ],
      ),
          // 오른쪽 위 언어 전환
          const Positioned(
            top: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [ThemeToggle(), LangToggle()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
