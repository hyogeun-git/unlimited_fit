import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'home/home_router.dart';
import 'login_screen.dart';
import '../i18n/i18n.dart';

/// 로그인 상태를 보고 로그인 화면 / 홈 화면 중 하나를 보여줌
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Supabase.instance.client.auth;
    return StreamBuilder<AuthState>(
      stream: auth.onAuthStateChange,
      builder: (context, _) {
        final session = auth.currentSession;
        if (session == null) {
          return const LoginScreen();
        }
        return HomeRouter(key: ValueKey(session.user.id));
      },
    );
  }
}

/// Supabase 오류 메시지를 한국어로
String authErrorToKorean(Object e) {
  final msg = e is AuthException ? e.message : e.toString();
  final lower = msg.toLowerCase();
  if (lower.contains('invalid login credentials')) {
    return tr('이메일 또는 비밀번호가 맞지 않아요.');
  }
  if (lower.contains('email not confirmed')) {
    return tr('이메일 인증이 아직 안 됐어요. 메일함을 확인해 주세요.');
  }
  if (lower.contains('already registered') || lower.contains('already exists')) {
    return tr('이미 가입된 이메일이에요.');
  }
  if (lower.contains('password')) {
    return tr('비밀번호 조건을 확인해 주세요. (6자 이상)');
  }
  if (lower.contains('rate limit')) {
    return tr('요청이 너무 많아요. 잠시 후 다시 시도해 주세요.');
  }
  if (lower.contains('socket') || lower.contains('network')) {
    return tr('인터넷 연결을 확인해 주세요.');
  }
  return tr('오류가 발생했어요: {0}', [msg]);
}
