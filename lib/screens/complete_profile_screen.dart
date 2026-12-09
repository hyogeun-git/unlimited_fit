import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/app_colors.dart';
import '../widgets/neon_widgets.dart';
import 'auth_gate.dart';
import 'signup_screen.dart';
import '../i18n/i18n.dart';
import '../i18n/lang_toggle.dart';
import '../theme/theme_toggle.dart';

/// 회원가입 2단계: 이메일 인증을 마친 뒤 이름·비밀번호 설정
class CompleteProfileScreen extends StatefulWidget {
  const CompleteProfileScreen({
    super.key,
    required this.onDone,
    required this.onCancel,
  });

  final VoidCallback onDone;
  final VoidCallback onCancel;

  @override
  State<CompleteProfileScreen> createState() => _CompleteProfileScreenState();
}

class _CompleteProfileScreenState extends State<CompleteProfileScreen> {
  final _nameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _password2Controller = TextEditingController();
  bool _loading = false;

  @override
  void dispose() {
    _nameController.dispose();
    _passwordController.dispose();
    _password2Controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final password = _passwordController.text;

    if (name.isEmpty || password.isEmpty) {
      showMessage(context, tr('이름과 비밀번호를 입력해 주세요.'));
      return;
    }
    if (password.length < 6) {
      showMessage(context, tr('비밀번호는 6자 이상이어야 해요.'));
      return;
    }
    if (password != _password2Controller.text) {
      showMessage(context, tr('비밀번호 확인이 일치하지 않아요.'));
      return;
    }

    setState(() => _loading = true);
    final db = Supabase.instance.client;
    final data = {'name': name, 'signup_done': true};
    try {
      try {
        await db.auth.updateUser(UserAttributes(password: password, data: data));
      } on AuthException catch (e) {
        // 예전과 같은 비밀번호면 비밀번호만 빼고 저장
        if (e.message.toLowerCase().contains('different')) {
          await db.auth.updateUser(UserAttributes(data: data));
        } else {
          rethrow;
        }
      }
      await db
          .from('profiles')
          .update({'name': name}).eq('id', db.auth.currentUser!.id);

      if (!mounted) return;
      widget.onDone();
    } catch (e) {
      if (mounted) showMessage(context, authErrorToKorean(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    return Scaffold(
      appBar: AppBar(
        actions: [
          const ThemeToggle(),
          const Center(child: LangToggle()),
          TextButton(
            onPressed: widget.onCancel,
            child: Text(tr('취소 (로그아웃)'),
                style: TextStyle(color: AppColors.textMuted)),
          ),
        ],
      ),
      body: CenteredForm(
        children: [
          const AppLogo(compact: true),
          const SizedBox(height: 12),
          const SignupStepIndicator(current: 2),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.verified_rounded,
                  color: AppColors.neon, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Text(tr('{0} 인증 완료', [email]),
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            ],
          ),
          const SizedBox(height: 28),
          NeonField(controller: _nameController, hint: tr('이름'), icon: Icons.badge),
          const SizedBox(height: 16),
          PasswordField(
              controller: _passwordController, hint: tr('비밀번호 (6자 이상)')),
          const SizedBox(height: 16),
          PasswordField(
            controller: _password2Controller,
            hint: tr('비밀번호 확인'),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 36),
          NeonButton(text: 'SIGN UP', onPressed: _save, loading: _loading),
        ],
      ),
    );
  }
}
