import 'package:flutter/material.dart';

import '../models/user_mode.dart';
import '../theme/app_colors.dart';
import 'brand_mark.dart';
import 'motion.dart';

/// 화면 아래에 짧은 메시지 띄우기
void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// 로고: 앱 아이콘(∞ 덤벨) + UNLIMITED FIT 글자
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fs = compact ? 24.0 : 32.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandMark(size: compact ? 64 : 92),
        SizedBox(height: compact ? 14 : 20),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: 'UNLIMITED ', style: TextStyle(color: AppColors.white)),
            TextSpan(text: 'FIT', style: TextStyle(color: AppColors.neon)),
          ]),
          style: TextStyle(
            fontSize: fs,
            fontWeight: FontWeight.w900,
            letterSpacing: 3,
            height: 1.1,
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 8),
          Text(
            'COACHING  ·  TRAINING  ·  GROWTH',
            style: TextStyle(
              color: AppColors.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 2.5,
            ),
          ),
        ],
      ],
    );
  }
}

/// COACH / ATHLETE 선택 토글
class ModeToggle extends StatelessWidget {
  const ModeToggle({super.key, required this.mode, required this.onChanged});

  final UserMode mode;
  final ValueChanged<UserMode> onChanged;

  @override
  Widget build(BuildContext context) {
    const height = 64.0;
    return FadeIn(
      child: Container(
      width: 300,
      height: height,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(height / 2),
        border: Border.all(color: AppColors.neonSoft.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(color: AppColors.neon.withValues(alpha: 0.25), blurRadius: 18),
        ],
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            alignment: mode == UserMode.coach
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.neon,
                  borderRadius: BorderRadius.circular(height / 2),
                  boxShadow: [
                    BoxShadow(
                        color: AppColors.neon.withValues(alpha: 0.6),
                        blurRadius: 14),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              _label(UserMode.coach),
              _label(UserMode.athlete),
            ],
          ),
        ],
      ),
    ),
    );
  }

  Widget _label(UserMode value) {
    final selected = mode == value;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(value),
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
              color: selected ? AppColors.white : AppColors.textMuted,
            ),
            child: Text(value.label),
          ),
        ),
      ),
    );
  }
}

/// 네온 테두리 입력창
class NeonField extends StatelessWidget {
  const NeonField({
    super.key,
    required this.controller,
    required this.hint,
    required this.icon,
    this.obscure = false,
    this.trailing,
    this.onSubmitted,
    this.keyboardType,
  });

  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final bool obscure;
  final Widget? trailing;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    return FadeIn(
      child: Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.neonSoft, width: 1.5),
        boxShadow: [
          BoxShadow(color: AppColors.neon.withValues(alpha: 0.25), blurRadius: 14),
        ],
      ),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        onSubmitted: onSubmitted,
        keyboardType: keyboardType,
        style: TextStyle(color: AppColors.white, fontSize: 18),
        cursorColor: AppColors.neon,
        decoration: InputDecoration(
          border: InputBorder.none,
          filled: false,
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.textMuted, fontSize: 18),
          prefixIcon: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Icon(icon, color: AppColors.neonSoft, size: 28),
          ),
          suffixIcon: trailing,
          contentPadding: const EdgeInsets.symmetric(vertical: 22),
        ),
      ),
    ),
    );
  }
}

/// 비밀번호 입력창 (눈 아이콘으로 보이기/숨기기)
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    this.hint = 'Password',
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    return NeonField(
      controller: widget.controller,
      hint: widget.hint,
      icon: Icons.lock,
      obscure: _obscure,
      onSubmitted: widget.onSubmitted,
      trailing: IconButton(
        icon: Icon(
          _obscure ? Icons.visibility_off : Icons.visibility,
          color: AppColors.textMuted,
        ),
        onPressed: () => setState(() => _obscure = !_obscure),
      ),
    );
  }
}

/// 하늘색 큰 버튼
class NeonButton extends StatelessWidget {
  const NeonButton({
    super.key,
    required this.text,
    required this.onPressed,
    this.loading = false,
  });

  final String text;
  final VoidCallback onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return FadeIn(
      child: Container(
      width: double.infinity,
      height: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(color: AppColors.neon.withValues(alpha: 0.55), blurRadius: 22),
        ],
      ),
      child: ElevatedButton(
        onPressed: loading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.neon,
          disabledBackgroundColor: AppColors.neon.withValues(alpha: 0.6),
          foregroundColor: AppColors.onNeon,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
          elevation: 0,
        ),
        child: loading
            ? InfinityLoader(size: 34, color: AppColors.onNeon)
            : Text(
                text,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                ),
              ),
      ),
    ),
    );
  }
}

/// 화면 가운데에 폭을 제한해서 배치 (PC에서 너무 넓어지지 않게)
class CenteredForm extends StatelessWidget {
  const CenteredForm({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    );
  }
}
