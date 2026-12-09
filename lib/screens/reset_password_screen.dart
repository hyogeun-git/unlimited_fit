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

/// 비밀번호 찾기: 이메일 → 인증 코드 → 새 비밀번호
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  late final _emailController = TextEditingController(text: widget.initialEmail);
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _password2Controller = TextEditingController();

  int _step = 0; // 0: 이메일, 1: 코드, 2: 새 비밀번호
  bool _loading = false;
  int _cooldown = 0;
  Timer? _timer;

  String get _email => _emailController.text.trim();

  @override
  void dispose() {
    _timer?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    _passwordController.dispose();
    _password2Controller.dispose();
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
        shouldCreateUser: false, // 가입된 계정에만 보냄
      );
      if (!mounted) return;
      setState(() => _step = 1);
      _startCooldown();
      showMessage(context, tr('인증 코드를 보냈어요. 메일함을 확인해 주세요.'));
    } catch (e) {
      if (!mounted) return;
      final msg = e is AuthException ? e.message.toLowerCase() : '';
      showMessage(
          context,
          msg.contains('not found') || msg.contains('signups not allowed')
              ? tr('가입되지 않은 이메일이에요.')
              : authErrorToKorean(e));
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
      if (mounted) setState(() => _step = 2);
    } catch (e) {
      if (!mounted) return;
      final msg = e is AuthException ? e.message.toLowerCase() : '';
      showMessage(
          context,
          msg.contains('expired') || msg.contains('invalid')
              ? tr('코드가 틀렸거나 만료됐어요. 다시 확인하거나 재전송해 주세요.')
              : authErrorToKorean(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _savePassword() async {
    final pw = _passwordController.text;
    if (pw.length < 6) {
      showMessage(context, tr('비밀번호는 6자 이상이어야 해요.'));
      return;
    }
    if (pw != _password2Controller.text) {
      showMessage(context, tr('비밀번호 확인이 일치하지 않아요.'));
      return;
    }
    setState(() => _loading = true);
    final auth = Supabase.instance.client.auth;
    try {
      try {
        await auth.updateUser(UserAttributes(
            password: pw, data: {'signup_done': true}));
      } on AuthException catch (e) {
        // 예전과 같은 비밀번호여도 그대로 진행
        if (!e.message.toLowerCase().contains('different')) rethrow;
        await auth.updateUser(UserAttributes(data: {'signup_done': true}));
      }
      AppSession.loginEmail = _email;
      AppSession.loginNotice.value = tr('비밀번호를 바꿨어요. 새 비밀번호로 로그인해 주세요.');
      await auth.signOut();
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) showMessage(context, authErrorToKorean(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(actions: const [ThemeToggle(), LangToggle(), SizedBox(width: 12)]),
      body: CenteredForm(
        children: [
          Icon(Icons.lock_reset_rounded, size: 64, color: AppColors.neon),
          const SizedBox(height: 16),
          Text(tr('비밀번호 찾기'),
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text(
            switch (_step) {
              0 => tr('가입한 이메일로 인증 코드를 보내 드려요.'),
              1 => tr('{0}\n로 보낸 인증 코드를 입력해 주세요.', [_email]),
              _ => tr('새 비밀번호를 정해 주세요.'),
            },
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: 32),
          if (_step == 0) ...[
            NeonField(
              controller: _emailController,
              hint: 'Email',
              icon: Icons.email,
              keyboardType: TextInputType.emailAddress,
              onSubmitted: (_) => _sendCode(),
            ),
            const SizedBox(height: 32),
            NeonButton(
                text: tr('인증 코드 받기'), onPressed: _sendCode, loading: _loading),
          ] else if (_step == 1) ...[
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
                    color:
                        _cooldown > 0 ? AppColors.textMuted : AppColors.neon),
              ),
            ),
          ] else ...[
            PasswordField(
                controller: _passwordController, hint: tr('새 비밀번호 (6자 이상)')),
            const SizedBox(height: 16),
            PasswordField(
              controller: _password2Controller,
              hint: tr('새 비밀번호 확인'),
              onSubmitted: (_) => _savePassword(),
            ),
            const SizedBox(height: 32),
            NeonButton(text: tr('저장'), onPressed: _savePassword, loading: _loading),
          ],
        ],
      ),
    );
  }
}
