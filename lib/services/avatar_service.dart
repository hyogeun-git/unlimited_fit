import 'dart:async';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'busy.dart';
import '../i18n/i18n.dart';

/// 프로필 사진: 올리기 · 지우기 · 다른 사람 사진 주소 불러오기(캐시)
class AvatarService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;
  static const _bucket = 'avatars';

  // ───────── 사진 주소 캐시 ─────────
  // 화면에 아바타가 여러 개 떠도 서버에는 한 번에 모아서 물어봄

  static final Map<String, String?> _cache = {};
  static final Map<String, Completer<String?>> _waiting = {};
  static Timer? _batchTimer;

  /// 사진 주소 바뀔 때 화면 다시 그리기용 (값은 의미 없음)
  static final changes = StreamController<String>.broadcast();

  /// 사용자 id → 사진 주소 (없으면 null)
  static Future<String?> url(String userId) {
    if (userId.isEmpty) return Future.value(null);
    if (_cache.containsKey(userId)) return Future.value(_cache[userId]);
    final c = _waiting.putIfAbsent(userId, () => Completer<String?>());
    _batchTimer ??= Timer(const Duration(milliseconds: 40), _flush);
    return c.future;
  }

  /// 이미 알고 있는 주소 넣어 두기 (목록을 불러올 때 같이 받은 경우)
  static void remember(String userId, String? url) {
    if (userId.isEmpty) return;
    _cache[userId] = url;
  }

  static Future<void> _flush() async {
    _batchTimer = null;
    final batch = Map.of(_waiting);
    _waiting.clear();
    if (batch.isEmpty) return;
    try {
      final rows = await _db
          .from('profiles')
          .select('id, avatar_url')
          .inFilter('id', batch.keys.toList());
      final found = {for (final r in rows) r['id'] as String: r['avatar_url'] as String?};
      batch.forEach((id, c) {
        _cache[id] = found[id];
        c.complete(found[id]);
      });
    } catch (_) {
      batch.forEach((id, c) => c.complete(null)); // 실패하면 글자 아바타로
    }
  }

  // ───────── 내 사진 ─────────

  /// 갤러리에서 사진 고르기 (취소하면 null). 자르기 화면으로 넘길 원본
  static Future<Uint8List?> pickBytes() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (file == null) return null;
    return file.readAsBytes();
  }

  /// 자른 사진(PNG) 올리고 내 프로필 사진으로 지정. 새 주소를 돌려줌
  static Future<String> uploadPng(Uint8List png) async {
    if (png.lengthInBytes > 2 * 1024 * 1024) {
      throw Exception(tr('사진이 너무 커요. 다른 사진을 골라 주세요.'));
    }
    return Busy.run<String>(() async {
      final path = '$_uid/${DateTime.now().millisecondsSinceEpoch}.png';
      final storage = _db.storage.from(_bucket);
      await storage.uploadBinary(path, png,
          fileOptions: const FileOptions(contentType: 'image/png', upsert: true));
      final url = storage.getPublicUrl(path);
      await _db.from('profiles').update({'avatar_url': url}).eq('id', _uid);
      await _removeOld(keep: path);
      _cache[_uid] = url;
      changes.add(_uid);
      return url;
    }, tr('사진 올리는 중…'));
  }

  /// 사진 지우기 (글자 아바타로 돌아감)
  static Future<void> remove() async {
    return Busy.run<void>(() async {
      await _db.from('profiles').update({'avatar_url': null}).eq('id', _uid);
      await _removeOld();
      _cache[_uid] = null;
      changes.add(_uid);
    }, tr('사진 지우는 중…'));
  }

  /// 내 폴더의 예전 사진 정리 (keep 은 남김). 실패해도 조용히
  static Future<void> _removeOld({String? keep}) async {
    try {
      final storage = _db.storage.from(_bucket);
      final files = await storage.list(path: _uid);
      final old = [
        for (final f in files)
          if ('$_uid/${f.name}' != keep) '$_uid/${f.name}'
      ];
      if (old.isNotEmpty) await storage.remove(old);
    } catch (_) {}
  }

  /// 회원 탈퇴 때 내 사진 전부 삭제
  static Future<void> removeAllMine() => _removeOld();
}
