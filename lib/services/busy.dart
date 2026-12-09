import 'package:flutter/foundation.dart';
import '../i18n/i18n.dart';

/// 추가·삭제·저장 같은 작업이 진행 중인지 (화면 전체 로딩 표시용)
///
/// 서비스 함수가 `Busy.run(() async { ... }, '삭제 중…')` 으로 감싸면
/// 작업이 끝날 때까지 화면에 로딩 표시가 뜨고, 그동안 다른 버튼을 못 눌러요.
class Busy {
  static final ValueNotifier<int> count = ValueNotifier(0);
  static final ValueNotifier<String> message = ValueNotifier(tr('처리 중…'));

  static Future<T> run<T>(Future<T> Function() task,
      [String text = '처리 중…']) async { // i18n-ignore
    message.value = text;
    count.value++;
    try {
      return await task();
    } finally {
      count.value--;
    }
  }
}
