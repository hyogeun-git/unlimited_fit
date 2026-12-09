import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../i18n/i18n.dart';
import 'busy.dart';

/// 코치 후기 한 개
class CoachReview {
  CoachReview({
    required this.id,
    required this.rating,
    required this.body,
    required this.author,
    required this.isMine,
    required this.createdAt,
    this.reply,
    this.repliedAt,
  });

  final String id;
  final int rating;
  final String body;

  /// null이면 익명
  final String? author;
  final bool isMine;
  final DateTime createdAt;
  final String? reply;
  final DateTime? repliedAt;

  factory CoachReview.fromMap(Map<String, dynamic> m) => CoachReview(
        id: m['id'] as String,
        rating: (m['rating'] as num).toInt(),
        body: (m['body'] as String?) ?? '',
        author: m['author'] as String?,
        isMine: m['is_mine'] == true,
        createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
        reply: m['reply'] as String?,
        repliedAt: m['replied_at'] == null
            ? null
            : DateTime.parse(m['replied_at'] as String).toLocal(),
      );
}

/// 내가 쓴 후기 (수정용)
class MyReview {
  MyReview(this.id, this.rating, this.body, this.anonymous);
  final String id;
  final int rating;
  final String body;
  final bool anonymous;
}

/// 코치 자격증
class CoachCert {
  CoachCert({
    required this.id,
    required this.title,
    required this.issuer,
    required this.status,
    this.imagePath,
    this.adminNote,
  });

  final String id;
  final String title;
  final String issuer;
  final String status; // pending / approved / rejected
  final String? imagePath;
  final String? adminNote;

  String get statusLabel => switch (status) {
        'approved' => tr('인증됨'),
        'rejected' => tr('반려됨'),
        _ => tr('확인 중'),
      };

  factory CoachCert.fromMap(Map<String, dynamic> m) => CoachCert(
        id: (m['id'] as String?) ?? '',
        title: (m['title'] as String?) ?? '',
        issuer: (m['issuer'] as String?) ?? '',
        status: (m['status'] as String?) ?? 'approved',
        imagePath: m['image_path'] as String?,
        adminNote: m['admin_note'] as String?,
      );
}

/// 코치 신뢰 정보 (평점·인증)
class CoachTrust {
  const CoachTrust(this.ratingAvg, this.ratingCount, this.verified);
  final double? ratingAvg;
  final int ratingCount;
  final bool verified;
}

class ReviewService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;

  /// 전체 코치의 평점·후기 수·인증 여부
  static Future<Map<String, CoachTrust>> trust() async {
    final rows = await _db.rpc('coach_trust') as List;
    return {
      for (final r in rows)
        (r as Map)['coach_id'] as String: CoachTrust(
          r['rating_avg'] == null ? null : (r['rating_avg'] as num).toDouble(),
          (r['rating_count'] as num?)?.toInt() ?? 0,
          r['verified'] == true,
        ),
    };
  }

  static Future<List<CoachReview>> reviewsOf(String coachId) async {
    final rows = await _db.rpc('coach_reviews_of', params: {'p_coach': coachId}) as List;
    return [for (final r in rows) CoachReview.fromMap(Map<String, dynamic>.from(r as Map))];
  }

  static Future<MyReview?> myReview(String linkId) async {
    final r = await _db
        .from('coach_reviews')
        .select('id, rating, body, anonymous')
        .eq('link_id', linkId)
        .maybeSingle();
    if (r == null) return null;
    return MyReview(r['id'] as String, (r['rating'] as num).toInt(),
        (r['body'] as String?) ?? '', r['anonymous'] == true);
  }

  static Future<void> save({
    required String linkId,
    required String coachId,
    required int rating,
    required String body,
    required bool anonymous,
    String? existingId,
  }) {
    return Busy.run<void>(() async {
      final data = {'rating': rating, 'body': body.trim(), 'anonymous': anonymous};
      if (existingId != null) {
        await _db.from('coach_reviews').update(data).eq('id', existingId);
      } else {
        await _db.from('coach_reviews').insert({
          ...data,
          'link_id': linkId,
          'coach_id': coachId,
          'athlete_id': _uid,
        });
      }
    }, tr('저장 중…'));
  }

  static Future<void> delete(String id) => Busy.run<void>(() async {
        await _db.from('coach_reviews').delete().eq('id', id);
      }, tr('삭제 중…'));

  static Future<void> reply(String reviewId, String text) => Busy.run<void>(() async {
        await _db.rpc('reply_review', params: {'p_review': reviewId, 'p_reply': text});
      }, tr('저장 중…'));

  // ───────── 자격 인증 ─────────

  /// 승인된 자격 (누구나)
  static Future<List<CoachCert>> certsOf(String coachId) async {
    final rows = await _db.rpc('coach_certs_of', params: {'p_coach': coachId}) as List;
    return [for (final r in rows) CoachCert.fromMap(Map<String, dynamic>.from(r as Map))];
  }

  /// 내가 올린 자격 (상태 포함)
  static Future<List<CoachCert>> myCerts() async {
    final rows = await _db
        .from('coach_certs')
        .select()
        .eq('coach_id', _uid)
        .order('created_at');
    return [for (final r in rows) CoachCert.fromMap(r)];
  }

  static Future<XFile?> pickCertImage() => ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2000,
        maxHeight: 2000,
        imageQuality: 85,
      );

  static Future<void> addCert(String title, String issuer, XFile? image) {
    return Busy.run<void>(() async {
      String? path;
      if (image != null) {
        final bytes = await image.readAsBytes();
        if (bytes.lengthInBytes > 5 * 1024 * 1024) {
          throw Exception(tr('사진이 너무 커요. 5MB 이하로 올려 주세요.'));
        }
        path = '$_uid/${DateTime.now().millisecondsSinceEpoch}.jpg';
        await _db.storage.from('certs').uploadBinary(path, bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'));
      }
      await _db.from('coach_certs').insert({
        'coach_id': _uid,
        'title': title.trim(),
        'issuer': issuer.trim(),
        'image_path': path,
      });
    }, tr('올리는 중…'));
  }

  static Future<void> deleteCert(CoachCert c) => Busy.run<void>(() async {
        await _db.from('coach_certs').delete().eq('id', c.id);
        if (c.imagePath != null) {
          try {
            await _db.storage.from('certs').remove([c.imagePath!]);
          } catch (_) {}
        }
      }, tr('삭제 중…'));
}
