import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/user_mode.dart';
import '../theme/app_colors.dart';
import '../widgets/neon_widgets.dart';
import 'auth_gate.dart';
import '../i18n/i18n.dart';
import '../i18n/lang_toggle.dart';
import '../theme/theme_toggle.dart';

/// 회원가입 1단계: 이메일 인증
/// (1) 이메일 입력 → 코드 받기  (2) 코드 입력 → 인증
/// 인증이 끝나면 홈 라우터가 '프로필 완성(이름·비밀번호)' 화면을 보여줌
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();
  bool _codeSent = false;
  bool _loading = false;
  int _cooldown = 0;
  Timer? _timer;

  String get _email => _emailController.text.trim();

  @override
  void dispose() {
    _timer?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _cooldown = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldown--);
      if (_cooldown <= 0) t.cancel();
    });
  }

  Future<void> _sendCode() async {
    if (_email.isEmpty || !_email.contains('@')) {
      showMessage(context, tr('이메일을 정확히 입력해 주세요.'));
      return;
    }
    setState(() => _loading = true);
    try {
      await Supabase.instance.client.auth.signInWithOtp(
        email: _email,
        shouldCreateUser: true,
      );
      if (!mounted) return;
      setState(() => _codeSent = true);
      _startCooldown();
      showMessage(context, tr('인증 코드를 보냈어요. 메일함을 확인해 주세요.'));
    } catch (e) {
      if (mounted) showMessage(context, authErrorToKorean(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _verify() async {
    final code = _codeController.text.trim();
    if (code.length < 6) {
      showMessage(context, tr('메일로 받은 인증 코드를 입력해 주세요.'));
      return;
    }
    setState(() => _loading = true);
    try {
      await Supabase.instance.client.auth.verifyOTP(
        type: OtpType.email,
        email: _email,
        token: code,
      );
      final auth = Supabase.instance.client.auth;
      final alreadyDone = auth.currentUser?.userMetadata?['signup_done'] == true;
      if (alreadyDone) {
        // 이미 가입을 마친 계정 → 로그인 화면으로 돌려보냄
        AppSession.loginEmail = _email;
        AppSession.loginNotice.value = tr('이미 가입된 이메일이에요. 비밀번호로 로그인해 주세요.\n비밀번호가 기억나지 않으면 Forgot Password?를 눌러 주세요.');
        await auth.signOut();
      }
      if (!mounted) return;
      // 새 계정이면 → 홈 라우터가 이름·비밀번호 입력 화면을 띄움
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      final msg = e is AuthException ? e.message.toLowerCase() : '';
      if (msg.contains('expired') || msg.contains('invalid')) {
        showMessage(context, tr('코드가 틀렸거나 만료됐어요. 다시 확인하거나 재전송해 주세요.'));
      } else {
        showMessage(context, authErrorToKorean(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _changeEmail() {
    _timer?.cancel();
    setState(() {
      _codeSent = false;
      _cooldown = 0;
      _codeController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(actions: const [ThemeToggle(), LangToggle(), SizedBox(width: 12)]),
      body: CenteredForm(
        children: [
          const AppLogo(compact: true),
          const SizedBox(height: 12),
          const _StepIndicator(current: 1),
          const SizedBox(height: 28),
          Text(
            tr('한 계정으로 코치·애슬릿 모드를 모두 쓸 수 있어요.\n모드는 로그인할 때 고르면 돼요.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 28),

          // 이메일 입력 (코드를 보낸 뒤엔 잠금)
          IgnorePointer(
            ignoring: _codeSent,
            child: Opacity(
              opacity: _codeSent ? 0.6 : 1,
              child: NeonField(
                controller: _emailController,
                hint: 'Email',
                icon: Icons.email,
                keyboardType: TextInputType.emailAddress,
                onSubmitted: (_) => _sendCode(),
              ),
            ),
          ),

          if (!_codeSent) ...[
            const SizedBox(height: 32),
            NeonButton(
                text: tr('인증 코드 받기'), onPressed: _sendCode, loading: _loading),
          ] else ...[
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _changeEmail,
                child: Text(tr('이메일 변경'),
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            ),
            const SizedBox(height: 4),
            NeonField(
              controller: _codeController,
              hint: tr('인증 코드'),
              icon: Icons.pin_rounded,
              keyboardType: TextInputType.number,
              onSubmitted: (_) => _verify(),
            ),
            const SizedBox(height: 32),
            NeonButton(text: 'VERIFY', onPressed: _verify, loading: _loading),
            const SizedBox(height: 16),
            TextButton(
              onPressed: _cooldown > 0 || _loading ? null : _sendCode,
              child: Text(
                _cooldown > 0 ? tr('코드 재전송 ({0}초 후 가능)', [_cooldown]) : tr('코드 재전송'),
                style: TextStyle(
                  color: _cooldown > 0 ? AppColors.textMuted : AppColors.neon,
                ),
              ),
            ),
            Text(
              tr('메일이 안 보이면 스팸함도 확인해 주세요.'),
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }
}

/// 가입 단계 표시: 1 이메일 인증 → 2 프로필 입력
class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.current});

  final int current;

  @override
  Widget build(BuildContext context) {
    Widget dot(int n, String label) {
      final active = n == current;
      final done = n < current;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor:
                active || done ? AppColors.neon : AppColors.surface,
            child: done
                ? Icon(Icons.check, size: 14, color: AppColors.onNeon)
                : Text('$n',
                    style: TextStyle(
                        fontSize: 12,
                        color: active ? AppColors.onNeon : AppColors.white)),
          ),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(
                color: active ? AppColors.white : AppColors.textMuted,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              )),
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        dot(1, tr('이메일 인증')),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: Icon(Icons.chevron_right, color: AppColors.textMuted),
        ),
        dot(2, tr('이름·비밀번호')),
      ],
    );
  }
}

/// 다른 화면에서도 쓰도록 공개
class SignupStepIndicator extends StatelessWidget {
  const SignupStepIndicator({super.key, required this.current});
  final int current;
  @override
  Widget build(BuildContext context) => _StepIndicator(current: current);
}
