import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'busy.dart';
import '../i18n/i18n.dart';

/// 알림 한 건
class AppNotification {
  AppNotification({
    required this.id,
    required this.kind,
    required this.mode,
    required this.title,
    required this.createdAt,
    this.body = '',
    this.linkType,
    this.linkId,
    this.readAt,
  });

  final String id;
  final String kind; // request / accepted / rejected / ended / video / feedback / program / payment
  final String mode; // coach / athlete
  final String title;
  final String body;
  final String? linkType; // coaching / video / program
  final String? linkId;
  final DateTime createdAt;
  DateTime? readAt;

  bool get isRead => readAt != null;

  factory AppNotification.fromMap(Map<String, dynamic> m) => AppNotification(
        id: m['id'] as String,
        kind: m['kind'] as String,
        mode: m['mode'] as String,
        title: m['title'] as String,
        body: (m['body'] as String?) ?? '',
        linkType: m['link_type'] as String?,
        linkId: m['link_id'] as String?,
        createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
        readAt: m['read_at'] == null
            ? null
            : DateTime.parse(m['read_at'] as String).toLocal(),
      );
}

/// 안 읽은 수 (알림 탭 / 메시지 탭 배지용)
class BadgeCounts {
  const BadgeCounts({
    this.coachNotifications = 0,
    this.athleteNotifications = 0,
    this.unreadMessages = 0,
  });

  final int coachNotifications;
  final int athleteNotifications;
  final int unreadMessages;
}

class NotificationService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;
  static String get _now => DateTime.now().toUtc().toIso8601String();

  static Future<List<AppNotification>> list() async {
    final rows = await _db
        .from('notifications')
        .select()
        .eq('user_id', _uid)
        .order('created_at', ascending: false)
        .limit(100);
    return rows.map(AppNotification.fromMap).toList();
  }

  static Future<void> markRead(String id) async {
    await _db
        .from('notifications')
        .update({'read_at': _now})
        .eq('id', id)
        .isFilter('read_at', null);
  }

  /// 이 모드의 알림 모두 읽음
  static Future<void> markAllRead(String mode) async {
    return Busy.run<void>(() async {
      await _db
          .from('notifications')
          .update({'read_at': _now})
          .eq('user_id', _uid)
          .eq('mode', mode)
          .isFilter('read_at', null);
    }, tr('처리 중…'));
  }

  static Future<void> delete(String id) async {
    return Busy.run<void>(() async {
      await _db.from('notifications').delete().eq('id', id);
    }, tr('삭제 중…'));
  }

  /// 이 모드의 알림 모두 지우기
  static Future<void> deleteAll(String mode) async {
    return Busy.run<void>(() async {
      await _db
          .from('notifications')
          .delete()
          .eq('user_id', _uid)
          .eq('mode', mode);
    }, tr('삭제 중…'));
  }

  static Future<BadgeCounts> badges() async {
    final rows = await _db.rpc('my_badges') as List<dynamic>;
    if (rows.isEmpty) return const BadgeCounts();
    final m = Map<String, dynamic>.from(rows.first as Map);
    return BadgeCounts(
      coachNotifications: (m['coach_notifications'] as num?)?.toInt() ?? 0,
      athleteNotifications: (m['athlete_notifications'] as num?)?.toInt() ?? 0,
      unreadMessages: (m['unread_messages'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 배지 숫자를 주기적으로 새로고침 (로그인해 있는 동안)
class Badges {
  static final ValueNotifier<BadgeCounts> counts =
      ValueNotifier<BadgeCounts>(const BadgeCounts());
  static Timer? _timer;

  static void start() {
    _timer?.cancel();
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => refresh());
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    counts.value = const BadgeCounts();
  }

  static Future<void> refresh() async {
    if (Supabase.instance.client.auth.currentUser == null) return;
    try {
      counts.value = await NotificationService.badges();
    } catch (_) {
      // 네트워크 오류 등은 다음 새로고침 때 다시 시도
    }
  }
}
