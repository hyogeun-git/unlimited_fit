import 'package:flutter/material.dart';

import '../../config/app_config.dart';
import '../../models/coaching.dart';
import '../../services/coaching_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/instagram_link.dart';
import '../../widgets/neon_widgets.dart';
import '../chat/chat_list_tab.dart';
import 'coach_profile_screen.dart';
import '../../i18n/i18n.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/motion.dart';

/// 커뮤니티 탭 (코치·애슬릿 공용)
/// 애슬릿: 내 코치(결제·공개 설정) + 코치 찾기 + 공개 코칭 현황
/// 코치: 코치 목록(내 카드 포함) + 공개 코칭 현황
class CommunityTab extends StatefulWidget {
  const CommunityTab({super.key, required this.isCoach});

  final bool isCoach;

  @override
  State<CommunityTab> createState() => _CommunityTabState();
}

class _CommunityData {
  _CommunityData(this.myLinks, this.coaches, this.publicLinks);
  final List<CoachingLink> myLinks;
  final List<CoachCard> coaches;
  final List<CoachingLink> publicLinks;
}

class _CommunityTabState extends State<CommunityTab> {
  late Future<_CommunityData> _future = _fetch();
  int _section = 0; // 0: 코치, 1: 코칭 현황

  // 코치 검색
  final _searchC = TextEditingController();
  String _query = '';
  final Set<String> _tags = {}; // 고른 전문 분야 (여러 개)
  bool _tagAll = true; // true: 고른 분야를 모두 하는 코치 / false: 하나라도 하는 코치
  int _method = 0; // 0: 전체, 1: 온라인, 2: 오프라인
  int _sort = 0; // 0: 기본, 1: 코칭 인원 많은 순, 2: 가격 낮은 순

  @override
  void dispose() {
    _searchC.dispose();
    super.dispose();
  }

  bool get _filtering =>
      _query.trim().isNotEmpty || _tags.isNotEmpty || _method != 0;

  void _clearFilters() {
    _searchC.clear();
    setState(() {
      _query = '';
      _tags.clear();
      _method = 0;
    });
  }

  /// 이름 · 소개 · 분야 · 지역에서 찾기 (띄어쓰기·대소문자 무시)
  List<CoachCard> _filtered(List<CoachCard> all) {
    String norm(String v) => v.toLowerCase().replaceAll(RegExp(r'\s'), '');
    final words = _query
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map(norm)
        .toList();
    final list = all.where((c) {
      final p = c.profile;
      if (_tags.isNotEmpty) {
        final ok = _tagAll
            ? _tags.every(p.tags.contains)
            : _tags.any(p.tags.contains);
        if (!ok) return false;
      }
      if (_method == 1 && !p.online) return false;
      if (_method == 2 && !p.offline) return false;
      if (words.isEmpty) return true;
      final hay = norm('${p.name} ${p.bio} ${p.tags.join(' ')} ${p.region}');
      return words.every(hay.contains);
    }).toList();
    if (_sort == 1) {
      list.sort((a, b) => (b.activeCount ?? -1).compareTo(a.activeCount ?? -1));
    } else if (_sort == 2) {
      list.sort((a, b) => (a.minPrice ?? 1 << 30).compareTo(b.minPrice ?? 1 << 30));
    } else if (_sort == 3) {
      // 평점 높은 순 (같으면 후기 많은 순, 후기 없으면 뒤로)
      list.sort((a, b) {
        final c = (b.ratingAvg ?? -1).compareTo(a.ratingAvg ?? -1);
        return c != 0 ? c : b.ratingCount.compareTo(a.ratingCount);
      });
    }
    return list;
  }

  Widget _searchBar() {
    // 선택된 칩: 밝은 하늘색 바탕 + 검은 굵은 글씨 (선택 안 됨: 어두운 바탕 + 흰 글씨)
    Widget chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          selectedColor: AppColors.neon,
          backgroundColor: AppColors.surface,
          side: BorderSide(
              color: selected
                  ? AppColors.neon
                  : AppColors.textMuted.withValues(alpha: 0.5)),
          labelStyle: TextStyle(
            color: selected ? AppColors.onNeon : AppColors.white,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
            fontSize: 13,
          ),
          visualDensity: VisualDensity.compact,
          onSelected: (_) => onTap(),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchC,
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            hintText: tr('이름 · 분야 · 지역 · 소개 검색 (예: 김코치 강남)'),
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: tr('지우기'),
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      _searchC.clear();
                      setState(() => _query = '');
                    },
                  ),
            isDense: true,
            filled: true,
            fillColor: AppColors.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 10),
        // 분야: 화면 폭에 맞춰 여러 줄로 (잘리지 않게)
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final t in coachTagOptions)
              chip(tr(t), _tags.contains(t), () => setState(() {
                    if (!_tags.remove(t)) _tags.add(t);
                  })),
          ],
        ),
        if (_tags.length >= 2)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(tr('분야 {0}개:', [_tags.length]),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
                chip(tr('모두 하는 코치'), _tagAll, () => setState(() => _tagAll = true)),
                chip(tr('하나라도 하는 코치'), !_tagAll, () => setState(() => _tagAll = false)),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  chip(tr('전체'), _method == 0, () => setState(() => _method = 0)),
                  chip(tr('온라인'), _method == 1, () => setState(() => _method = 1)),
                  chip(tr('오프라인'), _method == 2, () => setState(() => _method = 2)),
                ],
              ),
            ),
            PopupMenuButton<int>(
              tooltip: tr('정렬'),
              initialValue: _sort,
              onSelected: (v) => setState(() => _sort = v),
              itemBuilder: (_) => [
                PopupMenuItem(value: 0, child: Text(tr('기본 순'))),
                PopupMenuItem(value: 1, child: Text(tr('코칭 인원 많은 순'))),
                PopupMenuItem(value: 2, child: Text(tr('가격 낮은 순'))),
                PopupMenuItem(value: 3, child: Text(tr('평점 높은 순'))),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sort_rounded, size: 18, color: AppColors.neon),
                    const SizedBox(width: 4),
                    Text([tr('기본 순'), tr('인원 많은 순'), tr('가격 낮은 순'), tr('평점 높은 순')][_sort],
                        style: TextStyle(color: AppColors.neon, fontSize: 13)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );
  }

  Future<_CommunityData> _fetch() async {
    final my = widget.isCoach
        ? <CoachingLink>[]
        : await CoachingService.myLinksAsAthlete();
    final coaches = await CoachingService.coachCards();
    final pub = await CoachingService.publicLinks();
    return _CommunityData(my, coaches, pub);
  }

  Future<void> _reload() async {
    setState(() => _future = _fetch());
    await _future;
  }

  Future<void> _openCoach(CoachCard c) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          CoachProfileScreen(coachId: c.profile.id, isCoachMode: widget.isCoach),
    ));
    _reload();
  }

  // ───────── 초대 코드 (애슬릿) ─────────

  Future<void> _enterInvite() async {
    final c = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('초대 코드 입력')),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          maxLength: 6,
          style: const TextStyle(
              fontSize: 26, letterSpacing: 6, fontWeight: FontWeight.w800),
          textAlign: TextAlign.center,
          decoration: const InputDecoration(hintText: 'A1B2C3', counterText: ''),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: Text(tr('확인'))),
        ],
      ),
    );
    c.dispose();
    if (code == null || code.isEmpty) return;
    try {
      await CoachingService.acceptInvite(code);
      if (!mounted) return;
      showMessage(context, tr('코칭이 시작됐어요! 코치가 프로그램을 보내면 알려 드려요.'));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  // ───────── 내 코치 카드 동작 (애슬릿) ─────────

  Future<void> _pay(CoachingLink l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('결제하기')),
        content: Text(
          tr('{0} 코치 · {1}원\n\n⚠ 지금은 테스트 결제예요. 실제로 돈이 나가지 않고, 이용 기간만 연장돼요.\n(실제 결제는 PG사 연결 후 사용할 수 있어요)', [l.coachName, won(l.price ?? 0)]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('테스트 결제'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final until = await CoachingService.payTest(l.id);
      if (!mounted) return;
      showMessage(context, tr('결제됐어요. 이용 기간: ~{0}/{1}', [until.month, until.day]));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, tr('결제하지 못했어요: {0}', [friendlyError(e)]));
    }
  }

  Future<void> _end(CoachingLink link) async {
    final isPending = link.isPending;
    final reasonC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isPending ? tr('신청 취소') : tr('코칭 종료')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isPending
                  ? tr('{0} 코치에게 보낸 신청을 취소할까요?', [link.coachName])
                  : tr('{0} 코치와의 코칭을 종료할까요?\n받은 프로그램과 내 기록은 계속 볼 수 있어요.\n코치는 30일 동안만 내 기록을 읽기 전용으로 볼 수 있어요.', [link.coachName])),
              if (!isPending) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: reasonC,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: tr('종료 사유 (선택, 코치에게 전달돼요)'),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('아니요'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('네'))),
        ],
      ),
    );
    final reason = reasonC.text;
    reasonC.dispose();
    if (ok != true) return;
    try {
      await CoachingService.end(link.id, reason: reason);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _togglePublic(CoachingLink link, bool value) async {
    try {
      await CoachingService.setPublic(link.id, value);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_CommunityData>(
      future: _future,
      builder: (context, snap) {
        // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
          return const LoadingView();
        }
        if (snap.hasError) {
          return ErrorRetry(error: snap.error!, onRetry: _reload);
        }
        final data = snap.data!;
        final myLinks =
            data.myLinks.where((l) => l.isPending || l.isActive).toList();
        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!widget.isCoach) ...[
                      SectionTitle(
                        tr('내 코치'),
                        trailing: TextButton.icon(
                          onPressed: _enterInvite,
                          icon: const Icon(Icons.vpn_key_rounded, size: 18),
                          label: Text(tr('초대 코드 입력')),
                        ),
                      ),
                      if (myLinks.isEmpty)
                        Padding(
                          padding: EdgeInsets.all(12),
                          child: Text(tr('아직 코치가 없어요. 아래 코치 목록에서 프로필을 보고 신청해 보세요.'),
                              style: TextStyle(color: AppColors.textMuted)),
                        ),
                      for (final l in myLinks) _myCoachCard(l),
                      const SizedBox(height: 8),
                    ],
                    SegmentedButton<int>(
                      segments: [
                        ButtonSegment(
                            value: 0,
                            icon: const Icon(Icons.sports_rounded),
                            label: Text(tr('코치 {0}', [data.coaches.length]))),
                        ButtonSegment(
                            value: 1,
                            icon: const Icon(Icons.groups_rounded),
                            label: Text(tr('코칭 현황 {0}', [data.publicLinks.length]))),
                      ],
                      selected: {_section},
                      onSelectionChanged: (s) =>
                          setState(() => _section = s.first),
                    ),
                    const SizedBox(height: 8),
                    if (_section == 0) ..._coachList(data),
                    if (_section == 1) ..._publicList(data),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _myCoachCard(CoachingLink l) {
    final pay = l.paymentLabel;
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              NameAvatar(l.coachName, userId: l.coachId),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('{0} 코치', [l.coachName]),
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 16)),
                    Text(
                      [
                        l.statusKorean,
                        if (l.price != null) tr('{0}원', [won(l.price!)]),
                        if (l.isActive && pay.isNotEmpty) pay,
                      ].join(' · '),
                      style: TextStyle(
                          color: AppConfig.paymentsEnabled &&
                                  l.isActive &&
                                  l.needsPayment &&
                                  !l.isPaid
                              ? AppColors.danger
                              : AppColors.neonSoft),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: tr('메시지'),
                onPressed: () async {
                  await openChatWith(context, l.coachId, tr('{0} 코치', [l.coachName]));
                },
                icon: Icon(Icons.chat_bubble_rounded,
                    color: AppColors.neon),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (AppConfig.paymentsEnabled && l.isActive && l.needsPayment)
                FilledButton.icon(
                  onPressed: () => _pay(l),
                  icon: const Icon(Icons.credit_card_rounded),
                  label: Text(l.isPaid
                      ? tr('연장 결제 ({0}원)', [won(l.price!)])
                      : tr('결제하기 ({0}원)', [won(l.price!)])),
                ),
              TextButton(
                onPressed: () => _end(l),
                child: Text(l.isPending ? tr('신청 취소') : tr('코칭 종료'),
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            ],
          ),
          if (l.isActive)
            FadeIn(child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(tr('커뮤니티에 코칭 관계 공개')),
              subtitle: Text(tr('켜면 "코칭 현황"에 내 이름이 표시돼요.'),
                  style: TextStyle(color: AppColors.textMuted)),
              value: l.isPublic,
              onChanged: (v) => _togglePublic(l, v),
            )),
        ],
      ),
    );
  }

  List<Widget> _coachList(_CommunityData data) {
    if (data.coaches.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.all(16),
          child: Text(tr('등록된 코치가 아직 없어요.\n(설정에서 "코치로 활동하기"를 켠 사용자가 표시돼요)'),
              style: TextStyle(color: AppColors.textMuted)),
        ),
      ];
    }
    final linkByCoach = {for (final l in data.myLinks) l.coachId: l};
    final coaches = _filtered(data.coaches);
    return [
      _searchBar(),
      if (_filtering)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: Row(
            children: [
              Text(tr('검색 결과 {0}명', [coaches.length]),
                  style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
              const Spacer(),
              TextButton(onPressed: _clearFilters, child: Text(tr('조건 초기화'))),
            ],
          ),
        ),
      if (coaches.isEmpty)
        Padding(
          padding: EdgeInsets.all(16),
          child: Text(tr('조건에 맞는 코치가 없어요. 검색어나 분야를 바꿔 보세요.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textMuted)),
        ),
      for (final c in coaches)
        DarkCard(
          onTap: () => _openCoach(c),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NameAvatar(c.profile.name, radius: 26, userId: c.profile.id, url: c.profile.avatarUrl),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(tr('{0} 코치', [c.profile.name]),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 16)),
                        ),
                        if (CoachingService.isMe(c.profile.id)) ...[
                          const SizedBox(width: 6),
                          Text(tr('(나)'),
                              style: TextStyle(color: AppColors.textMuted)),
                        ],
                      ],
                    ),
                    TrustBadges(
                        ratingAvg: c.ratingAvg,
                        ratingCount: c.ratingCount,
                        verified: c.verified),
                    if (c.profile.instagram.isNotEmpty) InstagramChip(c.profile.instagram),
                    if (c.profile.bio.isNotEmpty)
                      Text(c.profile.bio,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: AppColors.textMuted)),
                    if (c.profile.tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final t in c.profile.tags)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: _tags.contains(t)
                                    ? AppColors.neon
                                    : AppColors.bg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(tr(t),
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: _tags.contains(t)
                                          ? AppColors.onNeon
                                          : AppColors.white,
                                      fontWeight: _tags.contains(t)
                                          ? FontWeight.w800
                                          : FontWeight.w400)),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (c.profile.methodLabel.isNotEmpty) c.profile.methodLabel,
                        if (c.activeCount != null) tr('코칭 중 {0}명', [c.activeCount]),
                        if (c.minPrice != null)
                          c.minPrice == 0 ? tr('무료 요금제') : tr('{0}원부터', [won(c.minPrice!)]),
                      ].join(' · '),
                      style: TextStyle(
                          color: AppColors.neonSoft, fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (!widget.isCoach && linkByCoach[c.profile.id] != null &&
                  (linkByCoach[c.profile.id]!.isPending ||
                      linkByCoach[c.profile.id]!.isActive))
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(linkByCoach[c.profile.id]!.statusKorean,
                      style: TextStyle(
                          color: AppColors.neon, fontWeight: FontWeight.w700)),
                )
              else
                Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
    ];
  }

  List<Widget> _publicList(_CommunityData data) {
    if (data.publicLinks.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.all(16),
          child: Text(tr('공개된 코칭 관계가 아직 없어요.\n(애슬릿이 "커뮤니티에 코칭 관계 공개"를 켜면 표시돼요)'),
              style: TextStyle(color: AppColors.textMuted)),
        ),
      ];
    }
    return [
      for (final l in data.publicLinks)
        DarkCard(
          child: Row(
            children: [
              NameAvatar(l.athleteName, radius: 18, userId: l.athleteId),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: l.athleteName,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(
                      text: tr('  님은  '),
                      style: TextStyle(color: AppColors.textMuted)),
                  TextSpan(
                      text: tr('{0} 코치', [l.coachName]),
                      style: TextStyle(
                          color: AppColors.neon, fontWeight: FontWeight.w700)),
                  TextSpan(
                      text: tr('에게 코칭받는 중'),
                      style: TextStyle(color: AppColors.textMuted)),
                ])),
              ),
            ],
          ),
        ),
    ];
  }
}
