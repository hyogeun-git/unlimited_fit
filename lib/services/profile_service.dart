import 'package:supabase_flutter/supabase_flutter.dart';
import 'avatar_service.dart';
import 'busy.dart';
import '../i18n/i18n.dart';

/// 내 프로필
class MyProfile {
  MyProfile({
    required this.name,
    required this.coachEnabled,
    required this.coachBio,
    this.acceptInquiries = true,
    this.showAthleteCount = true,
    this.coachTags = const [],
    this.coachOnline = true,
    this.coachOffline = false,
    this.coachRegion = '',
    this.instagram = '',
    this.avatarUrl,
  });

  String name;
  bool coachEnabled; // true면 커뮤니티 코치 목록에 표시
  String coachBio;
  bool acceptInquiries; // 코칭 관계 없는 사람의 문의 메시지 받기
  bool showAthleteCount; // 커뮤니티에 코칭 인원 공개
  List<String> coachTags; // 전문 분야 (최대 5개)
  bool coachOnline; // 온라인 코칭 가능
  bool coachOffline; // 오프라인(대면) 코칭 가능
  String coachRegion; // 오프라인 지역
  String instagram; // 인스타그램 아이디 (@ 없이)
  String? avatarUrl; // 프로필 사진
}

/// 입력한 인스타그램을 아이디만 남기기: "@abc", "instagram.com/abc/", "https://www.instagram.com/abc?igsh=…" → "abc"
String normalizeInstagram(String input) {
  var v = input.trim();
  final m = RegExp(r'instagram\.com/([A-Za-z0-9._]+)', caseSensitive: false).firstMatch(v);
  if (m != null) v = m.group(1)!;
  if (v.startsWith('@')) v = v.substring(1);
  return v.trim();
}

/// 인스타그램 아이디 규칙 (영문·숫자·마침표·밑줄 1~30자)
bool validInstagram(String v) => RegExp(r'^[A-Za-z0-9._]{1,30}$').hasMatch(v);

class ProfileService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;

  static Future<MyProfile> fetchMe() async {
    final row = await _db
        .from('profiles')
        .select('name, coach_enabled, coach_bio, accept_inquiries, show_athlete_count, '
            'coach_tags, coach_online, coach_offline, coach_region, instagram, avatar_url')
        .eq('id', _uid)
        .single();
    return MyProfile(
      name: (row['name'] as String?) ?? '',
      coachEnabled: (row['coach_enabled'] as bool?) ?? false,
      coachBio: (row['coach_bio'] as String?) ?? '',
      acceptInquiries: (row['accept_inquiries'] as bool?) ?? true,
      showAthleteCount: (row['show_athlete_count'] as bool?) ?? true,
      coachTags: ((row['coach_tags'] as List?) ?? const []).cast<String>().toList(),
      coachOnline: (row['coach_online'] as bool?) ?? true,
      coachOffline: (row['coach_offline'] as bool?) ?? false,
      coachRegion: (row['coach_region'] as String?) ?? '',
      instagram: (row['instagram'] as String?) ?? '',
      avatarUrl: row['avatar_url'] as String?,
    );
  }

  static Future<void> save(MyProfile p) async {
    return Busy.run<void>(() async {
      await _db.from('profiles').update({
        'name': p.name.trim(),
        'coach_enabled': p.coachEnabled,
        'coach_bio': p.coachBio.trim().isEmpty ? null : p.coachBio.trim(),
        'accept_inquiries': p.acceptInquiries,
        'show_athlete_count': p.showAthleteCount,
        'coach_tags': p.coachTags,
        'coach_online': p.coachOnline,
        'coach_offline': p.coachOffline,
        'coach_region': p.coachRegion.trim().isEmpty ? null : p.coachRegion.trim(),
        'instagram': p.instagram.trim().isEmpty ? null : p.instagram.trim(),
      }).eq('id', _uid);
    }, tr('저장 중…'));
  }

  /// 회원 탈퇴: 내 영상 파일 삭제 → 계정 삭제 → 로그아웃
  static Future<void> deleteAccount() async {
    return Busy.run<void>(() async {
      // 탈퇴가 막히는 경우(코칭 중)를 먼저 확인 → 파일을 지우기 전에 멈춤
      final active = await _db
          .from('coaching_links')
          .select('id')
          .eq('coach_id', _uid)
          .eq('status', 'active')
          .limit(1);
      if (active.isNotEmpty) {
        throw Exception(tr('코칭 중인 애슬릿이 있어요. 코치 모드에서 코칭을 먼저 종료해 주세요.'));
      }
      final storage = _db.storage.from('workout-videos');
      try {
        final files = await storage.list(path: _uid);
        if (files.isNotEmpty) {
          await storage.remove([for (final f in files) '$_uid/${f.name}']);
        }
      } catch (_) {
        // 파일 정리 실패해도 탈퇴는 진행
      }
      await AvatarService.removeAllMine();
      await _db.rpc('delete_my_account');
      // 계정이 이미 지워졌으니 이 기기의 로그인 정보만 정리
      await _db.auth.signOut(scope: SignOutScope.local);
    }, tr('탈퇴 처리 중…'));
  }
}
