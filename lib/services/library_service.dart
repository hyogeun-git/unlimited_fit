import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../i18n/i18n.dart';
import 'busy.dart';

/// 코치 종목 라이브러리 한 개 (시범 영상 · 자세 포인트)
class LibraryItem {
  LibraryItem({
    this.id,
    required this.name,
    this.cues = '',
    this.videoPath,
    this.videoUrl,
  });

  final String? id;
  final String name;
  final String cues;
  final String? videoPath;
  final String? videoUrl;

  bool get hasVideo => videoPath != null || (videoUrl ?? '').isNotEmpty;

  factory LibraryItem.fromMap(Map<String, dynamic> m) => LibraryItem(
        id: m['id'] as String?,
        name: (m['name'] as String?) ?? '',
        cues: (m['cues'] as String?) ?? '',
        videoPath: m['video_path'] as String?,
        videoUrl: m['video_url'] as String?,
      );
}

class LibraryService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;
  static const bucket = 'demo-videos';

  /// 종목 이름 비교용 (띄어쓰기·대소문자 무시, 서버와 같은 규칙)
  static String keyOf(String name) => name.toLowerCase().replaceAll(RegExp(r'\s'), '');

  /// 코치별 라이브러리 (애슬릿 화면에서 여러 번 부르지 않게 저장)
  static final Map<String, Future<Map<String, LibraryItem>>> _byCoach = {};

  static Future<List<LibraryItem>> mine() async {
    final rows = await _db
        .from('coach_exercises')
        .select()
        .eq('coach_id', _uid)
        .order('name');
    return [for (final r in rows) LibraryItem.fromMap(r)];
  }

  static Future<Map<String, LibraryItem>> forCoach(String coachId) {
    return _byCoach.putIfAbsent(coachId, () async {
      try {
        final rows = await _db.from('coach_exercises').select().eq('coach_id', coachId);
        return {
          for (final r in rows) keyOf(r['name'] as String): LibraryItem.fromMap(r),
        };
      } catch (_) {
        return <String, LibraryItem>{}; // SQL 실행 전이면 없음
      }
    });
  }

  static void clearCache() => _byCoach.clear();

  static Future<void> save(LibraryItem item, {XFile? newVideo, bool removeVideo = false}) {
    return Busy.run<void>(() async {
      String? path = removeVideo ? null : item.videoPath;
      String? oldPath;
      if (newVideo != null) {
        final bytes = await newVideo.readAsBytes();
        if (bytes.lengthInBytes > 50 * 1024 * 1024) {
          throw Exception(tr('영상이 너무 커요 ({0}MB). 50MB 이하로 짧게 잘라서 올려 주세요.',
              [(bytes.lengthInBytes / 1024 / 1024).toStringAsFixed(1)]));
        }
        final name = newVideo.name.toLowerCase();
        final ext = name.endsWith('.mov')
            ? 'mov'
            : name.endsWith('.webm')
                ? 'webm'
                : 'mp4';
        final mime = ext == 'mov' ? 'video/quicktime' : ext == 'webm' ? 'video/webm' : 'video/mp4';
        oldPath = item.videoPath;
        path = '$_uid/${DateTime.now().millisecondsSinceEpoch}.$ext';
        await _db.storage.from(bucket).uploadBinary(path, bytes,
            fileOptions: FileOptions(contentType: mime));
      } else if (removeVideo) {
        oldPath = item.videoPath;
      }
      final url = (item.videoUrl ?? '').trim();
      final data = {
        'coach_id': _uid,
        'name': item.name.trim(),
        'cues': item.cues.trim(),
        'video_path': path,
        'video_url': url.isEmpty ? null : url,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      if (item.id == null) {
        await _db.from('coach_exercises').insert(data);
      } else {
        await _db.from('coach_exercises').update(data).eq('id', item.id!);
      }
      if (oldPath != null && oldPath != path) {
        try {
          await _db.storage.from(bucket).remove([oldPath]);
        } catch (_) {}
      }
      clearCache();
    }, tr('저장 중…'));
  }

  static Future<void> delete(LibraryItem item) => Busy.run<void>(() async {
        await _db.from('coach_exercises').delete().eq('id', item.id!);
        if (item.videoPath != null) {
          try {
            await _db.storage.from(bucket).remove([item.videoPath!]);
          } catch (_) {}
        }
        clearCache();
      }, tr('삭제 중…'));

  static Future<String> videoUrl(String path) =>
      _db.storage.from(bucket).createSignedUrl(path, 3600);
}
