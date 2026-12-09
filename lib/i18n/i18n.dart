import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'strings_en.dart';
import 'server_en.dart';

/// 앱 화면 언어
enum AppLang { ko, en }

/// 언어 설정 (KOR / ENG)
///
/// 화면 글자는 한국어 원문을 그대로 키로 써요.
///   tr('프로그램')                → ENG: 'Program'
///   tr('{0}님의 기록', [name])    → ENG: "{0}'s records"
/// 새 글자를 추가하면 strings_en.dart 에 영어를 넣어 주세요.
/// (빠진 번역 찾기: dart run tools/check_i18n.dart)
class I18n {
  static const _prefKey = 'app_lang';

  static final ValueNotifier<AppLang> lang = ValueNotifier(AppLang.ko);

  static bool get isEn => lang.value == AppLang.en;

  /// 앱 시작 때 한 번: 저장된 언어 → 없으면 기기 언어 (한국어가 아니면 영어)
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getString(_prefKey);
      if (saved != null) {
        lang.value = saved == 'en' ? AppLang.en : AppLang.ko;
        return;
      }
    } catch (_) {}
    final code = PlatformDispatcher.instance.locale.languageCode;
    lang.value = code == 'ko' ? AppLang.ko : AppLang.en;
  }

  static Future<void> set(AppLang l) async {
    if (lang.value == l) return;
    lang.value = l;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefKey, l == AppLang.en ? 'en' : 'ko');
    } catch (_) {}
  }

  static void toggle() => set(isEn ? AppLang.ko : AppLang.en);
}

/// 화면 글자 번역. [ko]는 한국어 원문, {0} {1} … 자리에 [args]가 들어가요.
String tr(String ko, [List<Object?> args = const []]) {
  final en = I18n.isEn;
  var s = en ? (enStrings[ko] ?? ko) : ko;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    var v = a is String ? a : '$a';
    // 서버에서 온 오류 문구(예외 메시지)도 영어로
    if (en && a is! String && a is! num) v = trServer(v);
    s = s.replaceAll('{$i}', v);
  }
  return s;
}

/// 서버(DB)에서 만든 한국어 문구 → 영어 (오류 메시지, 알림 제목·내용)
String trServer(String text) {
  if (!I18n.isEn || text.isEmpty) return text;
  var s = text;
  final exact = serverExact[s.trim()];
  if (exact != null) return exact;
  for (final e in serverExact.entries) {
    if (s.contains(e.key)) s = s.replaceAll(e.key, e.value);
  }
  for (final p in serverPatterns) {
    s = s.replaceAllMapped(p.$1, (m) {
      var out = p.$2;
      for (var g = m.groupCount; g >= 1; g--) {
        out = out.replaceAll('\$$g', m.group(g) ?? '');
      }
      return out;
    });
  }
  return s;
}

/// 같은 한국어가 화면마다 다른 영어일 때 (예: '종료' 버튼 = End, 상태 = Ended)
String trBoth(String ko, String en) => I18n.isEn ? en : ko;

/// 데이터로 저장된 한국어 값(분야 태그·종목 이름 등)을 화면에 보일 때
String trData(String value) => I18n.isEn ? (enStrings[value] ?? value) : value;
