import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../services/avatar_service.dart';
import '../i18n/i18n.dart';
import 'motion.dart';

/// 빈 화면 안내
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle = '',
    this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return FadeIn(
      child: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: AppColors.neon),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textMuted)),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    ),
    );
  }
}

/// 섹션 제목
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return FadeIn(
      child: Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(text,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.neonSoft)),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    ),
    );
  }
}

/// 어두운 카드
class DarkCard extends StatelessWidget {
  const DarkCard({super.key, required this.child, this.onTap, this.padding});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return FadeIn(
      child: PressScale(
        enabled: onTap != null,
        child: _card(),
      ),
    );
  }

  Widget _card() {
    return Card(
      color: AppColors.surface,
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.neonSoft.withValues(alpha: 0.25)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding ?? const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );
  }
}

/// 프로필 동그라미: 사진이 있으면 사진, 없으면 이름 첫 글자
///  · url 을 알면 바로 넘기고, 모르면 userId 만 넘기면 알아서 불러옴
class NameAvatar extends StatefulWidget {
  const NameAvatar(this.name, {super.key, this.radius = 22, this.userId, this.url});

  final String name;
  final double radius;
  final String? userId;
  final String? url;

  @override
  State<NameAvatar> createState() => _NameAvatarState();
}

class _NameAvatarState extends State<NameAvatar> {
  String? _url;
  StreamSubscription<String>? _sub;

  @override
  void initState() {
    super.initState();
    _url = (widget.url?.isNotEmpty ?? false) ? widget.url : null;
    _resolve();
    // 내 사진을 바꾸면 화면의 내 아바타도 바로 바뀜
    _sub = AvatarService.changes.stream.listen((id) {
      if (id == widget.userId) _resolve();
    });
  }

  @override
  void didUpdateWidget(covariant NameAvatar old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId || old.url != widget.url) _resolve();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _resolve() async {
    if (widget.url != null && widget.url!.isNotEmpty) {
      if (_url != widget.url) setState(() => _url = widget.url);
      return;
    }
    final id = widget.userId;
    if (id == null || id.isEmpty) {
      if (_url != null) setState(() => _url = null);
      return;
    }
    final u = await AvatarService.url(id);
    if (mounted && u != _url) setState(() => _url = u);
  }

  @override
  Widget build(BuildContext context) {
    final letter = Text(
      widget.name.isEmpty ? '?' : widget.name.characters.first,
      style: TextStyle(
          color: AppColors.neon,
          fontWeight: FontWeight.w800,
          fontSize: widget.radius * 0.8),
    );
    final url = _url;
    return CircleAvatar(
      radius: widget.radius,
      backgroundColor: AppColors.neon.withValues(alpha: 0.2),
      foregroundImage: url == null ? null : NetworkImage(url),
      onForegroundImageError: url == null ? null : (_, __) {},
      child: letter,
    );
  }
}

/// 내용 폭 제한 (PC에서 너무 넓어지지 않게)
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child, this.width = 760});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: child,
      ),
    );
  }
}

/// 불러오기 실패 표시
class ErrorRetry extends StatelessWidget {
  const ErrorRetry({super.key, required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return FadeIn(
      child: EmptyState(
      icon: Icons.error_outline,
      title: tr('불러오지 못했어요'),
      subtitle: '$error',
      action: FilledButton(onPressed: onRetry, child: Text(tr('다시 시도'))),
    ),
    );
  }
}

/// "PostgrestException(message: 기록이 있는 종목은…, code: …)" → "기록이 있는 종목은…"
String friendlyError(Object e) {
  final s = e.toString();
  final m = RegExp(r'message: (.+?)(?:, code:|, details:|\)$)').firstMatch(s);
  var msg = (m?.group(1) ?? s).trim();
  msg = msg.replaceFirst(RegExp(r'^Exception: '), '');
  return trServer(msg); // 서버 오류 문구도 영어로
}
