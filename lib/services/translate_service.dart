import 'package:supabase_flutter/supabase_flutter.dart';

import '../i18n/i18n.dart';

/// 번역 실패 이유
enum TranslateFail {
  /// 번역 서비스가 아직 연결 안 됨 (서버 함수 배포·API 키 전)
  notReady,

  /// 하루 번역 한도 초과
  limit,

  /// 번역 서비스 오류
  failed,
}

class TranslateException implements Exception {
  TranslateException(this.reason);
  final TranslateFail reason;
}

/// 메시지 번역 (서버 함수 "translate" 사용, 앱에는 API 키 없음)
class TranslateService {
  static final _db = Supabase.instance.client;
  static final _memory = <String, String>{}; // "메시지id:언어" → 번역문

  static final _hangul = RegExp(r'[가-힣]'); // i18n-ignore
  static final _latin = RegExp(r'[A-Za-z]');

  /// 지금 화면 언어 = 번역할 언어
  static String get target => I18n.isEn ? 'en' : 'ko';

  /// 이 메시지에 "번역 보기"를 보여줄지 (이미 내 언어면 필요 없음)
  static bool needs(String text) {
    final ko = _hangul.allMatches(text).length;
    final en = _latin.allMatches(text).length;
    if (target == 'en') return ko > 0;
    return en >= 2 && ko < en / 3;
  }

  static String? cached(String messageId) => _memory['$messageId:$target'];

  static Future<String> translate(String messageId) async {
    final lang = target;
    final key = '$messageId:$lang';
    final hit = _memory[key];
    if (hit != null) return hit;

    // 1) 이미 번역해 둔 게 있으면 바로 (서버 함수 호출 X)
    try {
      final row = await _db
          .from('message_translations')
          .select('body')
          .eq('message_id', messageId)
          .eq('lang', lang)
          .maybeSingle();
      final body = row?['body'] as String?;
      if (body != null) return _memory[key] = body;
    } catch (_) {
      // 표가 아직 없거나(SQL 실행 전) 오류 → 서버 함수로
    }

    // 2) 서버 함수로 번역
    try {
      final res = await _db.functions.invoke(
        'translate',
        body: {'message_id': messageId, 'target': lang},
      );
      final data = res.data;
      final text = data is Map ? data['text'] as String? : null;
      if (text == null || text.isEmpty) {
        throw TranslateException(TranslateFail.failed);
      }
      return _memory[key] = text;
    } on TranslateException {
      rethrow;
    } on FunctionException catch (e) {
      if (e.status == 429) throw TranslateException(TranslateFail.limit);
      if (e.status == 502) throw TranslateException(TranslateFail.failed);
      throw TranslateException(TranslateFail.notReady); // 404(함수 없음) · 503(키 없음) 등
    } catch (_) {
      throw TranslateException(TranslateFail.notReady);
    }
  }
}
