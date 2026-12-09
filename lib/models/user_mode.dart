import 'package:flutter/foundation.dart';
import '../i18n/i18n.dart';

/// 로그인 모드: 코치 / 애슬릿
enum UserMode {
  coach,
  athlete;

  String get label => this == UserMode.coach ? 'COACH' : 'ATHLETE';
  String get korean => this == UserMode.coach ? tr('코치') : tr('애슬릿');

  static UserMode fromName(String? name) =>
      name == 'coach' ? UserMode.coach : UserMode.athlete;
}

/// 앱 전체에서 공유하는 현재 모드
class AppSession {
  /// null이면 아직 정해지지 않음 (DB에 저장된 마지막 모드를 사용)
  static final ValueNotifier<UserMode?> mode = ValueNotifier<UserMode?>(null);

  /// 모드를 바꾼 뒤 처음 열 탭 (알림에서 이동할 때)
  static int? pendingTab;

  /// 이메일+비밀번호로 로그인했는지 (= 가입이 끝난 계정)
  static bool passwordLogin = false;

  /// 로그인 화면에 미리 채울 이메일
  static String? loginEmail;

  /// 로그인 화면에 띄울 안내 메시지 (값이 바뀌면 로그인 화면이 바로 표시)
  static final ValueNotifier<String?> loginNotice = ValueNotifier<String?>(null);
}
