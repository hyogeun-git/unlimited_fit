import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/coaching.dart';
import 'busy.dart';
import '../i18n/i18n.dart';
import 'review_service.dart';

/// 코치-애슬릿 연결 관련 DB 작업
class CoachingService {
  static SupabaseClient get _db => Supabase.instance.client;
  static String get _uid => _db.auth.currentUser!.id;

  static const _linkSelect =
      '*, coach:profiles!coaching_links_coach_id_fkey(name), '
      'athlete:profiles!coaching_links_athlete_id_fkey(name)';

  /// 코치 목록 (나 제외)
  static Future<List<CoachProfile>> listCoaches() async {
    final rows = await _db
        .from('profiles')
        .select(CoachProfile.selectColumns)
        .eq('coach_enabled', true)
        .neq('id', _uid)
        .order('name');
    return rows.map(CoachProfile.fromMap).toList();
  }

  /// 애슬릿 입장: 내가 신청한/코칭 받는 관계
  static Future<List<CoachingLink>> myLinksAsAthlete() async {
    final rows = await _db
        .from('coaching_links')
        .select(_linkSelect)
        .eq('athlete_id', _uid)
        .order('created_at', ascending: false);
    // 셀프 코칭은 '내 코치' 목록에서 빼요
    return rows.map(CoachingLink.fromMap).where((l) => !l.isSelf).toList();
  }

  /// 코치 입장: 나에게 온 신청 + 코칭 중인 애슬릿
  static Future<List<CoachingLink>> myLinksAsCoach() async {
    final rows = await _db
        .from('coaching_links')
        .select(_linkSelect)
        .eq('coach_id', _uid)
        .inFilter('status', ['pending', 'active'])
        .order('created_at', ascending: false);
    // 셀프 코칭(나)은 맨 위에
    final list = rows.map(CoachingLink.fromMap).toList();
    list.sort((a, b) => (b.isSelf ? 1 : 0) - (a.isSelf ? 1 : 0));
    return list;
  }

  // ───────── 셀프 코칭 (코치 = 나) ─────────

  /// 내 셀프 코칭 관계 (없으면 null)
  static Future<CoachingLink?> selfLink() async {
    final row = await _db
        .from('coaching_links')
        .select(_linkSelect)
        .eq('coach_id', _uid)
        .eq('athlete_id', _uid)
        .maybeSingle();
    return row == null ? null : CoachingLink.fromMap(row);
  }

  /// 셀프 코칭 시작 (이미 있으면 다시 시작)
  static Future<CoachingLink> startSelf() async {
    return Busy.run<CoachingLink>(() async {
      await _db.rpc('start_self_coaching');
      return (await selfLink())!;
    }, tr('셀프 코칭 준비 중…'));
  }

  /// 셀프 코칭 끝내기 (만든 프로그램과 기록은 그대로 남아요)
  static Future<void> endSelf() async {
    return Busy.run<void>(() async {
      await _db.rpc('end_self_coaching');
    }, tr('종료하는 중…'));
  }

  /// 코칭 신청 (거절·종료됐던 관계면 다시 신청). planId: 고른 요금제
  static Future<void> request(String coachId, String message,
      {String? planId}) async {
    return Busy.run<void>(() async {
      final existing = await _db
          .from('coaching_links')
          .select('id')
          .eq('coach_id', coachId)
          .eq('athlete_id', _uid)
          .maybeSingle();
      if (existing == null) {
        await _db.from('coaching_links').insert({
          'coach_id': coachId,
          'athlete_id': _uid,
          'message': message,
          'plan_id': planId,
        });
      } else {
        await _db.from('coaching_links').update({
          'status': 'pending',
          'message': message,
          'plan_id': planId,
        }).eq('id', existing['id'] as String);
      }
    }, tr('신청 중…'));
  }

  /// 테스트 결제 → 이용 기간 마지막 날 반환
  /// (실제 PG사 연결 시 이 함수만 바꾸면 됨)
  static Future<DateTime> payTest(String linkId) async {
    final res = await _db.rpc('pay_coaching_test', params: {'p_link': linkId});
    return DateTime.parse(res as String);
  }

  // ───────── 요금제 ─────────

  static Future<List<CoachPlan>> myPlans() async {
    final rows = await _db
        .from('coach_plans')
        .select()
        .eq('coach_id', _uid)
        .order('created_at');
    return rows.map(CoachPlan.fromMap).toList();
  }

  static Future<List<CoachPlan>> plansOf(String coachId) async {
    final rows = await _db
        .from('coach_plans')
        .select()
        .eq('coach_id', coachId)
        .eq('active', true)
        .order('price');
    return rows.map(CoachPlan.fromMap).toList();
  }

  static Future<void> savePlan(CoachPlan p) async {
    return Busy.run<void>(() async {
      final data = {
        'title': p.title.trim(),
        'price': p.price,
        'period_days': p.periodDays,
        'description': p.description.trim().isEmpty ? null : p.description.trim(),
        'active': p.active,
        'refund_policy':
            p.refundPolicy.trim().isEmpty ? null : p.refundPolicy.trim(),
      };
      if (p.id == null) {
        final row =
            await _db.from('coach_plans').insert(data).select('id').single();
        p.id = row['id'] as String;
      } else {
        await _db.from('coach_plans').update(data).eq('id', p.id!);
      }
    }, tr('저장 중…'));
  }

  static Future<void> deletePlan(String id) async {
    return Busy.run<void>(() async {
      await _db.from('coach_plans').delete().eq('id', id);
    }, tr('삭제 중…'));
  }

  // ───────── 커뮤니티 ─────────

  /// 코치 목록 + 코칭 인원 + 요금제 (나 포함, 코치 모드에서 내 카드 확인용)
  static Future<List<CoachCard>> coachCards() async {
    final profiles = await _db
        .from('profiles')
        .select(CoachProfile.selectColumns)
        .eq('coach_enabled', true)
        .order('name');
    final stats = await _db.rpc('coach_stats') as List<dynamic>;
    final plans = await _db
        .from('coach_plans')
        .select()
        .eq('active', true)
        .order('price');
    final statMap = <String, Map<String, dynamic>>{
      for (final s in stats)
        (s as Map)['coach_id'] as String: Map<String, dynamic>.from(s)
    };
    // 평점·인증 (SQL v21 실행 전이면 없이 표시)
    Map<String, CoachTrust> trust = {};
    try {
      trust = await ReviewService.trust();
    } catch (_) {}
    final planMap = <String, List<CoachPlan>>{};
    for (final p in plans) {
      final plan = CoachPlan.fromMap(p);
      planMap.putIfAbsent(plan.coachId, () => []).add(plan);
    }
    return [
      for (final p in profiles)
        CoachCard(
          profile: CoachProfile.fromMap(p),
          activeCount: (statMap[p['id']]?['active_count'] as num?)?.toInt(),
          publicCount:
              (statMap[p['id']]?['public_count'] as num?)?.toInt() ?? 0,
          plans: planMap[p['id']] ?? const [],
          ratingAvg: trust[p['id']]?.ratingAvg,
          ratingCount: trust[p['id']]?.ratingCount ?? 0,
          verified: trust[p['id']]?.verified ?? false,
        ),
    ];
  }

  /// 공개된 코칭 관계 (coachId를 주면 그 코치만)
  static Future<List<CoachingLink>> publicLinks({String? coachId}) async {
    var q = _db
        .from('coaching_links')
        .select(_linkSelect)
        .eq('is_public', true)
        .eq('status', 'active');
    if (coachId != null) q = q.eq('coach_id', coachId);
    final rows = await q.order('updated_at', ascending: false).limit(100);
    return rows.map(CoachingLink.fromMap).toList();
  }

  static bool isMe(String id) => id == _uid;

  /// 신청 취소 / 코칭 종료 (코치가 진행 중인 코칭을 끝낼 때는 사유 필수)
  static Future<void> end(String linkId, {String reason = ''}) async {
    return Busy.run<void>(() async {
      await _db.from('coaching_links').update({
        'status': 'ended',
        'end_reason': reason.trim().isEmpty ? null : reason.trim(),
      }).eq('id', linkId);
    }, tr('종료하는 중…'));
  }

  /// 코치: 종료 후 30일 이내 애슬릿 (기록 읽기 전용)
  static Future<List<CoachingLink>> recentlyEndedAsCoach() async {
    final since =
        DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String();
    final rows = await _db
        .from('coaching_links')
        .select(_linkSelect)
        .eq('coach_id', _uid)
        .eq('status', 'ended')
        .gt('ended_at', since)
        .order('ended_at', ascending: false);
    return rows.map(CoachingLink.fromMap).where((l) => !l.isSelf).toList();
  }

  // ───────── 초대 코드 ─────────

  /// 코치: 초대 코드 만들기 (7일 유효, 1회용)
  static Future<String> createInvite({String? planId}) async {
    return Busy.run<String>(() async {
      final code = await _db.rpc('create_invite', params: {'p_plan': planId});
      return code as String;
    }, tr('코드 만드는 중…'));
  }

  /// 코치: 내가 만든 초대 코드 (최근 30개)
  static Future<List<InviteInfo>> myInvites() async {
    final rows = await _db
        .from('coach_invites')
        .select('id, code, expires_at, used_at, '
            'used:profiles!coach_invites_used_by_fkey(name), plan:coach_plans(title)')
        .eq('coach_id', _uid)
        .order('created_at', ascending: false)
        .limit(30);
    return rows.map(InviteInfo.fromMap).toList();
  }

  static Future<void> cancelInvite(String id) async {
    return Busy.run<void>(() async {
      await _db.from('coach_invites').delete().eq('id', id);
    }, tr('취소하는 중…'));
  }

  /// 애슬릿: 초대 코드 입력 → 바로 코칭 시작
  static Future<void> acceptInvite(String code) async {
    return Busy.run<void>(() async {
      await _db.rpc('accept_invite', params: {'p_code': code.trim()});
    }, tr('연결 중…'));
  }

  // ───────── 차단 ─────────

  static Future<void> block(String athleteId) async {
    return Busy.run<void>(() async {
      await _db.from('coach_blocks').upsert(
        {'coach_id': _uid, 'athlete_id': athleteId},
        onConflict: 'coach_id,athlete_id',
      );
    }, tr('차단하는 중…'));
  }

  static Future<void> unblock(String athleteId) async {
    return Busy.run<void>(() async {
      await _db
          .from('coach_blocks')
          .delete()
          .eq('coach_id', _uid)
          .eq('athlete_id', athleteId);
    }, tr('처리 중…'));
  }

  /// 내가 차단한 사람 [(id, 이름)]
  static Future<List<(String, String)>> blockedList() async {
    final rows = await _db
        .from('coach_blocks')
        .select('athlete_id, athlete:profiles!coach_blocks_athlete_id_fkey(name)')
        .eq('coach_id', _uid)
        .order('created_at', ascending: false);
    return [
      for (final r in rows)
        (
          r['athlete_id'] as String,
          ((r['athlete'] as Map?)?['name'] as String?) ?? '',
        )
    ];
  }

  /// 코치: 수락(true) / 거절(false)
  static Future<void> respond(String linkId, bool accept) async {
    return Busy.run<void>(() async {
      await _db
          .from('coaching_links')
          .update({'status': accept ? 'active' : 'rejected'})
          .eq('id', linkId);
    }, tr('처리 중…'));
  }

  /// 커뮤니티에 코칭 관계 공개 여부
  static Future<void> setPublic(String linkId, bool isPublic) async {
    return Busy.run<void>(() async {
      await _db
          .from('coaching_links')
          .update({'is_public': isPublic})
          .eq('id', linkId);
    }, tr('저장 중…'));
  }
}
