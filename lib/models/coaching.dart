import '../config/app_config.dart';
import '../i18n/i18n.dart';

/// 코치-애슬릿 관계
class CoachingLink {
  CoachingLink({
    required this.id,
    required this.coachId,
    required this.athleteId,
    required this.status,
    this.coachName = '',
    this.athleteName = '',
    this.message = '',
    this.isPublic = false,
    this.planId,
    this.price,
    this.paidUntil,
    this.endedAt,
    this.endReason = '',
  });

  final String id;
  final String coachId;
  final String athleteId;
  final String status; // pending / active / rejected / ended
  final String coachName;
  final String athleteName;
  final String message;
  final bool isPublic;

  /// 선택한 요금제 / 신청 시점 가격(원) / 결제한 이용 기간 마지막 날
  final String? planId;
  final int? price;
  final DateTime? paidUntil;

  /// 종료 시각 / 종료 사유
  final DateTime? endedAt;
  final String endReason;

  bool get isEnded => status == 'ended';

  /// 종료 후 코치가 기록을 볼 수 있는 마지막 날 (종료 + 30일)
  DateTime? get recordsVisibleUntil =>
      endedAt?.add(const Duration(days: 30));

  bool get needsPayment => (price ?? 0) > 0;

  /// 오늘 기준으로 이용 기간 안인지
  bool get isPaid {
    final p = paidUntil;
    if (p == null) return false;
    final now = DateTime.now();
    return !p.isBefore(DateTime(now.year, now.month, now.day));
  }

  /// "결제 완료 ~12/24" / "결제 대기" / "무료" (결제 기능을 끄면 빈 문자열)
  String get paymentLabel {
    if (!AppConfig.paymentsEnabled) return '';
    if (!needsPayment) return price == 0 ? tr('무료') : '';
    if (isPaid) return tr('이용 중 ~{0}/{1}', [paidUntil!.month, paidUntil!.day]);
    if (paidUntil != null) return tr('기간 만료 ({0}/{1})', [paidUntil!.month, paidUntil!.day]);
    return tr('결제 대기');
  }

  /// 셀프 코칭 (코치 = 나 자신)
  bool get isSelf => coachId == athleteId;

  bool get isPending => status == 'pending';
  bool get isActive => status == 'active';

  String get statusKorean => switch (status) {
        'pending' => tr('신청 중'),
        'active' => tr('코칭 중'),
        'rejected' => tr('거절됨'),
        'ended' => tr('종료됨'),
        _ => status,
      };

  factory CoachingLink.fromMap(Map<String, dynamic> m) {
    final coach = m['coach'] as Map<String, dynamic>?;
    final athlete = m['athlete'] as Map<String, dynamic>?;
    return CoachingLink(
      id: m['id'] as String,
      coachId: m['coach_id'] as String,
      athleteId: m['athlete_id'] as String,
      status: m['status'] as String,
      coachName: (coach?['name'] as String?) ?? '',
      athleteName: (athlete?['name'] as String?) ?? '',
      message: (m['message'] as String?) ?? '',
      isPublic: (m['is_public'] as bool?) ?? false,
      planId: m['plan_id'] as String?,
      price: (m['price'] as num?)?.toInt(),
      paidUntil: m['paid_until'] == null
          ? null
          : DateTime.parse(m['paid_until'] as String),
      endedAt: m['ended_at'] == null
          ? null
          : DateTime.parse(m['ended_at'] as String).toLocal(),
      endReason: (m['end_reason'] as String?) ?? '',
    );
  }
}

/// 코치 목록에 보이는 코치 프로필
/// 코치 전문 분야 (커뮤니티 검색 필터)
const coachTagOptions = [
  '파워리프팅', // i18n-ignore
  '보디빌딩', // i18n-ignore
  '다이어트', // i18n-ignore
  '근력 향상', // i18n-ignore
  '초보자', // i18n-ignore
  '재활·체형 교정', // i18n-ignore
  '역도', // i18n-ignore
  '크로스핏', // i18n-ignore
  '여성 전문', // i18n-ignore
  '대회 준비', // i18n-ignore
];

class CoachProfile {
  CoachProfile({
    required this.id,
    required this.name,
    this.bio = '',
    this.tags = const [],
    this.online = true,
    this.offline = false,
    this.region = '',
    this.instagram = '',
    this.avatarUrl,
  });

  final String id;
  final String name;
  final String bio;
  final String instagram; // @ 없는 아이디
  final String? avatarUrl;

  /// 인스타그램 프로필 주소
  String get instagramUrl => 'https://www.instagram.com/$instagram/';
  final List<String> tags;
  final bool online;
  final bool offline;
  final String region;

  /// "온라인 · 오프라인(서울 강남)"
  String get methodLabel => [
        if (online) tr('온라인'),
        if (offline) region.isEmpty ? tr('오프라인') : tr('오프라인({0})', [region]),
      ].join(' · ');

  static const selectColumns =
      'id, name, coach_bio, coach_tags, coach_online, coach_offline, coach_region, instagram, avatar_url';

  factory CoachProfile.fromMap(Map<String, dynamic> m) => CoachProfile(
        id: m['id'] as String,
        name: (m['name'] as String?) ?? '',
        bio: (m['coach_bio'] as String?) ?? '',
        tags: ((m['coach_tags'] as List?) ?? const []).cast<String>(),
        online: (m['coach_online'] as bool?) ?? true,
        offline: (m['coach_offline'] as bool?) ?? false,
        region: (m['coach_region'] as String?) ?? '',
        instagram: (m['instagram'] as String?) ?? '',
        avatarUrl: m['avatar_url'] as String?,
      );
}

/// 코치 요금제
class CoachPlan {
  CoachPlan({
    this.id,
    required this.coachId,
    this.title = '',
    this.price = 0,
    this.periodDays = 30,
    this.description = '',
    this.active = true,
    this.refundPolicy = '',
  });

  String? id;
  final String coachId;
  String title;
  int price;
  int periodDays;
  String description;
  bool active;

  /// 환불 규정 (코치가 작성)
  String refundPolicy;

  factory CoachPlan.fromMap(Map<String, dynamic> m) => CoachPlan(
        id: m['id'] as String?,
        coachId: m['coach_id'] as String,
        title: (m['title'] as String?) ?? '',
        price: (m['price'] as num?)?.toInt() ?? 0,
        periodDays: (m['period_days'] as num?)?.toInt() ?? 30,
        description: (m['description'] as String?) ?? '',
        active: (m['active'] as bool?) ?? true,
        refundPolicy: (m['refund_policy'] as String?) ?? '',
      );

  /// "99,000원 / 30일"
  String get priceLabel =>
      price == 0 ? tr('무료 / {0}일', [periodDays]) : tr('{0}원 / {1}일', [won(price), periodDays]);
}

/// 1234567 → "1,234,567"
String won(int v) {
  final s = v.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

/// 커뮤니티 코치 카드 정보
class CoachCard {
  CoachCard({
    required this.profile,
    this.activeCount,
    this.publicCount = 0,
    this.plans = const [],
    this.ratingAvg,
    this.ratingCount = 0,
    this.verified = false,
  });

  final CoachProfile profile;

  /// 평점 평균 (후기 없으면 null) · 후기 수 · 자격 인증 여부
  final double? ratingAvg;
  final int ratingCount;
  final bool verified;

  /// 코칭 중인 인원 (코치가 비공개로 하면 null)
  final int? activeCount;
  final int publicCount;
  final List<CoachPlan> plans;

  /// 가장 저렴한 요금제 가격
  int? get minPrice => plans.isEmpty
      ? null
      : plans.map((p) => p.price).reduce((a, b) => a < b ? a : b);
}

/// 코치가 만든 초대 코드
class InviteInfo {
  InviteInfo({
    required this.id,
    required this.code,
    required this.expiresAt,
    this.usedAt,
    this.usedByName = '',
    this.planTitle = '',
  });

  final String id;
  final String code;
  final DateTime expiresAt;
  final DateTime? usedAt;
  final String usedByName;
  final String planTitle;

  bool get isUsed => usedAt != null;
  bool get isExpired => !isUsed && expiresAt.isBefore(DateTime.now());

  String get statusLabel => isUsed
      ? tr('사용됨{0}', [usedByName.isNotEmpty ? ' ($usedByName)' : ''])
      : isExpired
          ? tr('기간 만료')
          : tr('사용 가능 · ~{0}/{1}', [expiresAt.month, expiresAt.day]);

  factory InviteInfo.fromMap(Map<String, dynamic> m) => InviteInfo(
        id: m['id'] as String,
        code: m['code'] as String,
        expiresAt: DateTime.parse(m['expires_at'] as String).toLocal(),
        usedAt: m['used_at'] == null
            ? null
            : DateTime.parse(m['used_at'] as String).toLocal(),
        usedByName: ((m['used'] as Map?)?['name'] as String?) ?? '',
        planTitle: ((m['plan'] as Map?)?['title'] as String?) ?? '',
      );
}
