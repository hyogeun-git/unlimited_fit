import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/user_mode.dart';
import 'busy.dart';
import '../i18n/i18n.dart';

/// 베타 의견 보내기
class FeedbackService {
  static SupabaseClient get _db => Supabase.instance.client;

  static String get platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.linux => 'linux',
      _ => 'other',
    };
  }

  /// kind: bug / idea / etc
  static Future<void> send(String kind, String message) async {
    return Busy.run<void>(() async {
      await _db.from('beta_feedback').insert({
        'user_id': _db.auth.currentUser!.id,
        'kind': kind,
        'mode': AppSession.mode.value?.name,
        'message': message.trim(),
        'app_version': AppConfig.version,
        'platform': platform,
      });
    }, tr('보내는 중…'));
  }
}
