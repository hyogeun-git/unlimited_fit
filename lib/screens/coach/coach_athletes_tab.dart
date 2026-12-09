import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/body.dart';
import '../../models/coaching.dart';
import '../../services/body_service.dart';
import '../../services/coaching_service.dart';
import '../../services/dashboard_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/coach_today_panel.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import '../../widgets/rpe_gap_chip.dart';
import '../chat/chat_list_tab.dart';
import 'coach_athlete_detail_screen.dart';
import '../../i18n/i18n.dart';
import '../../widgets/motion.dart';

/// 코치 > 애슬릿 탭: 초대 · 코칭 신청 관리 · 내 애슬릿 · 종료된 애슬릿(30일 읽기 전용)
class CoachAthletesTab extends StatefulWidget {
  const CoachAthletesTab({super.key});

  @override
  State<CoachAthletesTab> createState() => _CoachAthletesTabState();
}

class _AthletesData {
  _AthletesData(this.links, this.ended);
  final List<CoachingLink> links;
  final List<CoachingLink> ended;
}

class _CoachAthletesTabState extends State<CoachAthletesTab> {
  late Future<_AthletesData> _future = _fetch();
  Map<String, RpeGap> _rpe = {};
  List<DashboardRow> _dash = [];

  Future<_AthletesData> _fetch() async {
    final links = await CoachingService.myLinksAsCoach();
    final ended = await CoachingService.recentlyEndedAsCoach();
    try {
      _rpe = await BodyService.myAthletesRpeGap();
    } catch (_) {
      _rpe = {}; // RPE 표시는 부가 기능이라 실패해도 목록은 보여줌
    }
    try {
      _dash = await DashboardService.load();
    } catch (_) {
      _dash = []; // 대시보드도 부가 기능 (SQL 실행 전이면 안 보임)
    }
    return _AthletesData(links, ended);
  }

  Future<void> _reload() async {
    setState(() => _future = _fetch());
    await _future;
  }

  Future<void> _accept(CoachingLink link) async {
    try {
      await CoachingService.respond(link.id, true);
      if (!mounted) return;
      showMessage(context, tr('{0}님의 코칭을 시작해요!', [link.athleteName]));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 거절 (선택: 차단까지)
  Future<void> _reject(CoachingLink link) async {
    var alsoBlock = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('{0}님 신청 거절', [link.athleteName])),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('거절하면 7일 동안 다시 신청할 수 없어요.')),
              const SizedBox(height: 8),
              FadeIn(child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: alsoBlock,
                onChanged: (v) => setLocal(() => alsoBlock = v ?? false),
                title: Text(tr('차단하기')),
                subtitle: Text(tr('신청·메시지·초대 코드를 모두 막아요. 설정에서 풀 수 있어요.')),
              )),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('취소'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('거절'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await CoachingService.respond(link.id, false);
      if (alsoBlock) await CoachingService.block(link.athleteId);
      if (!mounted) return;
      showMessage(context, alsoBlock ? tr('거절하고 차단했어요.') : tr('신청을 거절했어요.'));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 초대 코드 만들기
  Future<void> _invite() async {
    List<CoachPlan> plans;
    try {
      plans = (await CoachingService.myPlans()).where((p) => p.active).toList();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
      return;
    }
    if (!mounted) return;
    String? planId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('애슬릿 초대하기')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('초대 코드를 만들어 애슬릿에게 보내 주세요.\n애슬릿이 커뮤니티 탭에서 코드를 입력하면 바로 코칭이 시작돼요.')),
                const SizedBox(height: 12),
                if (plans.isNotEmpty) ...[
                  Text(tr('적용할 요금제 (선택)'),
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: Text(tr('선택 안 함')),
                        selected: planId == null,
                        onSelected: (_) => setLocal(() => planId = null),
                      ),
                      for (final p in plans)
                        ChoiceChip(
                          label: Text('${p.title} · ${p.priceLabel}'),
                          selected: planId == p.id,
                          onSelected: (_) => setLocal(() => planId = p.id),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('취소'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('코드 만들기'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final code = await CoachingService.createInvite(planId: planId);
      if (!mounted) return;
      final share = tr('[언리미티드 핏] 코칭 초대 코드: {0}\n앱 → 애슬릿 모드 → 커뮤니티 → "초대 코드 입력"에 넣어 주세요. (7일 동안 1회 사용)', [code]);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('초대 코드')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(code,
                  style: TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 8,
                      color: AppColors.neon)),
              const SizedBox(height: 8),
              Text(tr('7일 동안 1명이 사용할 수 있어요.'),
                  style: TextStyle(color: AppColors.textMuted)),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: share));
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text(tr('안내 문구를 복사했어요. 카톡 등에 붙여 넣으세요.'))));
                }
              },
              icon: const Icon(Icons.copy_rounded),
              label: Text(tr('안내 문구 복사')),
            ),
            FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('확인'))),
          ],
        ),
      );
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 보낸 초대 코드 목록 · 취소
  Future<void> _showInvites() async {
    List<InviteInfo> list;
    try {
      list = await CoachingService.myInvites();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('보낸 초대 코드')),
          content: SizedBox(
            width: 440,
            child: list.isEmpty
                ? Text(tr('만든 초대 코드가 없어요.'))
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final inv in list)
                          FadeIn(child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(inv.code,
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 3,
                                    color: inv.isUsed || inv.isExpired
                                        ? AppColors.textMuted
                                        : AppColors.neon)),
                            subtitle: Text([
                              inv.statusLabel,
                              if (inv.planTitle.isNotEmpty) inv.planTitle,
                            ].join(' · ')),
                            trailing: TextButton(
                              onPressed: () async {
                                try {
                                  await CoachingService.cancelInvite(inv.id);
                                  setLocal(() => list = [
                                        for (final x in list)
                                          if (x.id != inv.id) x
                                      ]);
                                } catch (e) {
                                  if (ctx.mounted) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(content: Text(friendlyError(e))));
                                  }
                                }
                              },
                              child: Text(
                                  inv.isUsed || inv.isExpired ? tr('목록에서 삭제') : tr('취소'),
                                  style: TextStyle(color: AppColors.danger)),
                            ),
                          )),
                      ],
                    ),
                  ),
          ),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx), child: Text(tr('닫기'))),
          ],
        ),
      ),
    );
  }

  Future<void> _openDetail(CoachingLink l) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CoachAthleteDetailScreen(link: l),
    ));
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_AthletesData>(
      future: _future,
      builder: (context, snap) {
        // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
          return const LoadingView();
        }
        if (snap.hasError) {
          return ErrorRetry(error: snap.error!, onRetry: _reload);
        }
        final pending = snap.data!.links.where((l) => l.isPending).toList();
        final active = snap.data!.links.where((l) => l.isActive).toList();
        final ended = snap.data!.ended;

        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DarkCard(
                      child: Row(
                        children: [
                          Icon(Icons.qr_code_2_rounded,
                              color: AppColors.neon, size: 32),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              tr('오프라인 회원도 초대 코드로 바로 연결할 수 있어요.'),
                              style: TextStyle(color: AppColors.textMuted),
                            ),
                          ),
                          TextButton(
                            onPressed: _showInvites,
                            child: Text(tr('보낸 코드')),
                          ),
                          const SizedBox(width: 4),
                          FilledButton.icon(
                            onPressed: _invite,
                            icon: const Icon(Icons.person_add_alt_1_rounded),
                            label: Text(tr('초대하기')),
                          ),
                        ],
                      ),
                    ),
                    // 오늘 할 일 · 수행률
                    CoachTodayPanel(
                      rows: _dash,
                      onOpen: (id) {
                        final l = active.where((x) => x.athleteId == id);
                        if (l.isNotEmpty) _openDetail(l.first);
                      },
                    ),
                    if (pending.isNotEmpty) ...[
                      SectionTitle(tr('코칭 신청 {0}건', [pending.length])),
                      for (final l in pending) _pendingCard(l),
                    ],
                    SectionTitle(tr('내 애슬릿 {0}명', [active.length])),
                    if (active.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                            tr('신청을 수락하거나 초대 코드로 연결하면 여기에 표시돼요.\n(⚙ 설정에서 "코치로 활동하기"를 켜면 커뮤니티 코치 목록에도 보여요)'),
                            style: TextStyle(color: AppColors.textMuted)),
                      ),
                    for (final l in active) _activeCard(l),
                    if (ended.isNotEmpty) ...[
                      SectionTitle(tr('종료된 애슬릿')),
                      Padding(
                        padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(tr('종료 후 30일 동안 기록을 읽기 전용으로 볼 수 있어요.'),
                            style: TextStyle(
                                color: AppColors.textMuted, fontSize: 12)),
                      ),
                      for (final l in ended) _endedCard(l),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _pendingCard(CoachingLink l) {
    return DarkCard(
      child: Row(
        children: [
          NameAvatar(l.athleteName, userId: l.athleteId),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.athleteName,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 16)),
                if (l.price != null)
                  Text(tr('요금제 {0}원', [won(l.price!)]),
                      style: TextStyle(color: AppColors.neonSoft)),
                if (l.message.isNotEmpty)
                  Text('"${trServer(l.message)}"',
                      style: TextStyle(color: AppColors.textMuted)),
              ],
            ),
          ),
          IconButton(
            tooltip: tr('메시지'),
            onPressed: () => openChatWith(context, l.athleteId, l.athleteName),
            icon: const Icon(Icons.chat_bubble_outline_rounded),
          ),
          TextButton(
            onPressed: () => _reject(l),
            child: Text(tr('거절'), style: TextStyle(color: AppColors.textMuted)),
          ),
          const SizedBox(width: 4),
          FilledButton(onPressed: () => _accept(l), child: Text(tr('수락'))),
        ],
      ),
    );
  }

  Widget _activeCard(CoachingLink l) {
    return DarkCard(
      onTap: () => _openDetail(l),
      child: Row(
        children: [
          NameAvatar(l.athleteName, userId: l.athleteId),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.isSelf ? tr('나 (셀프 코칭)') : l.athleteName,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 16)),
                if (l.isSelf)
                  Text(tr('내 프로그램을 직접 짜고 기록해요'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
                if (_rpe[l.athleteId]?.enough ?? false)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: RpeGapChip(_rpe[l.athleteId]!),
                  ),
                if (l.paymentLabel.isNotEmpty)
                  Text(l.paymentLabel,
                      style: TextStyle(
                          color: AppColors.neonSoft, fontSize: 13)),
              ],
            ),
          ),
          if (!l.isSelf)
            IconButton(
              tooltip: tr('메시지'),
              onPressed: () => openChatWith(context, l.athleteId, l.athleteName),
              icon: Icon(Icons.chat_bubble_rounded, color: AppColors.neon),
            ),
          Icon(Icons.chevron_right, color: AppColors.textMuted),
        ],
      ),
    );
  }

  Widget _endedCard(CoachingLink l) {
    final until = l.recordsVisibleUntil;
    return Opacity(
      opacity: 0.7,
      child: DarkCard(
        onTap: () => _openDetail(l),
        child: Row(
          children: [
            NameAvatar(l.athleteName, userId: l.athleteId),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.athleteName,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    tr('종료{0}{1}', [l.endReason.isNotEmpty ? ' · ${l.endReason}' : '', until != null ? tr(' · 기록 열람 ~{0}/{1}', [until.month, until.day]) : '']),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                  ),
                ],
              ),
            ),
            Icon(Icons.lock_clock_rounded, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}
