import 'package:flutter/material.dart';

import '../../models/coaching.dart';
import '../../services/coaching_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/coach_reviews_section.dart';
import '../../widgets/common.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/instagram_link.dart';
import '../../widgets/neon_widgets.dart';
import '../chat/chat_list_tab.dart';
import '../../i18n/i18n.dart';
import '../../widgets/motion.dart';

/// 코치 프로필: 소개 · 요금제 · 공개 코칭 현황 · 메시지 · 코칭 신청
class CoachProfileScreen extends StatefulWidget {
  const CoachProfileScreen({
    super.key,
    required this.coachId,
    required this.isCoachMode,
  });

  final String coachId;

  /// 코치 모드에서 보는 중이면 신청 버튼 숨김
  final bool isCoachMode;

  @override
  State<CoachProfileScreen> createState() => _CoachProfileScreenState();
}

class _ProfileData {
  _ProfileData(this.card, this.publicLinks, this.myLink);
  final CoachCard card;
  final List<CoachingLink> publicLinks;
  final CoachingLink? myLink;
}

class _CoachProfileScreenState extends State<CoachProfileScreen> {
  late Future<_ProfileData> _future = _fetch();

  Future<_ProfileData> _fetch() async {
    final cards = await CoachingService.coachCards();
    final card = cards.where((c) => c.profile.id == widget.coachId).toList();
    if (card.isEmpty) {
      throw Exception(tr('코치 활동을 하지 않는 사용자예요.'));
    }
    final pub = await CoachingService.publicLinks(coachId: widget.coachId);
    CoachingLink? mine;
    if (!widget.isCoachMode) {
      final links = await CoachingService.myLinksAsAthlete();
      final m = links.where((l) => l.coachId == widget.coachId).toList();
      if (m.isNotEmpty) mine = m.first;
    }
    return _ProfileData(card.first, pub, mine);
  }

  void _reload() => setState(() => _future = _fetch());

  Future<void> _request(CoachCard c, CoachPlan? plan) async {
    final controller = TextEditingController();
    final message = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('{0} 코치에게 코칭 신청', [c.profile.name])),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (plan != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.neon.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(tr('{0} · {1}\n(결제는 코치와 직접 진행해요){2}', [plan.title, plan.priceLabel, plan.refundPolicy.isNotEmpty ? tr('\n환불: {0}', [plan.refundPolicy]) : ''])),
                ),
              TextField(
                controller: controller,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: tr('목표나 운동 경력을 짧게 적어 주세요. (선택)'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: Text(tr('신청하기'))),
        ],
      ),
    );
    controller.dispose();
    if (message == null) return;
    try {
      await CoachingService.request(c.profile.id, message, planId: plan?.id);
      if (!mounted) return;
      showMessage(context, tr('신청했어요. 코치가 수락하면 알림으로 알려 드려요.'));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('코치 프로필'))),
      body: FutureBuilder<_ProfileData>(
        future: _future,
        builder: (context, snap) {
          // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const LoadingView();
          }
          if (snap.hasError) {
            return ErrorRetry(error: snap.error!, onRetry: _reload);
          }
          final d = snap.data!;
          final c = d.card;
          final isMe = CoachingService.isMe(c.profile.id);
          final mine = d.myLink;
          final linked = mine != null && (mine.isPending || mine.isActive);
          final canRequest = !widget.isCoachMode && !isMe && !linked;

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              MaxWidth(
                width: 640,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 프로필 머리
                    DarkCard(
                      child: Column(
                        children: [
                          NameAvatar(c.profile.name, radius: 40, userId: c.profile.id, url: c.profile.avatarUrl),
                          const SizedBox(height: 10),
                          Text(tr('{0} 코치', [c.profile.name]),
                              style: const TextStyle(
                                  fontSize: 22, fontWeight: FontWeight.w900)),
                          TrustBadges(
                              ratingAvg: c.ratingAvg,
                              ratingCount: c.ratingCount,
                              verified: c.verified,
                              center: true),
                          const SizedBox(height: 4),
                          Text(
                              c.activeCount != null
                                  ? tr('코칭 중 {0}명', [c.activeCount])
                                  : tr('코칭 인원 비공개'),
                              style:
                                  TextStyle(color: AppColors.neonSoft)),
                          if (c.profile.methodLabel.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(c.profile.methodLabel,
                                style: TextStyle(
                                    color: AppColors.textMuted, fontSize: 13)),
                          ],
                          if (c.profile.instagram.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            InstagramButton(c.profile.instagram),
                          ],
                          if (c.profile.tags.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              alignment: WrapAlignment.center,
                              children: [
                                for (final t in c.profile.tags)
                                  Chip(
                                    label: Text(tr(t)),
                                    visualDensity: VisualDensity.compact,
                                    backgroundColor: AppColors.bg,
                                  ),
                              ],
                            ),
                          ],
                          if (c.profile.bio.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(c.profile.bio, textAlign: TextAlign.center),
                          ],
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              if (!isMe)
                                OutlinedButton.icon(
                                  onPressed: () => openChatWith(context,
                                      c.profile.id, tr('{0} 코치', [c.profile.name])),
                                  icon: const Icon(Icons.chat_bubble_rounded),
                                  label: Text(tr('메시지로 문의')),
                                ),
                              if (canRequest && c.plans.isEmpty)
                                FilledButton.icon(
                                  onPressed: () => _request(c, null),
                                  icon: const Icon(Icons.how_to_reg_rounded),
                                  label: Text(tr('코칭 신청')),
                                ),
                            ],
                          ),
                          if (linked)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(
                                  tr('내 상태: {0}{1}', [mine!.statusKorean, mine!.isActive && mine!.paymentLabel.isNotEmpty ? ' · ${mine!.paymentLabel}' : '']),
                                  style: TextStyle(
                                      color: AppColors.neon,
                                      fontWeight: FontWeight.w700)),
                            ),
                          if (isMe)
                            Padding(
                              padding: EdgeInsets.only(top: 10),
                              child: Text(
                                  tr('내 프로필이에요. 소개·요금제는 ⚙ 설정에서 바꿀 수 있어요.'),
                                  style: TextStyle(color: AppColors.textMuted)),
                            ),
                        ],
                      ),
                    ),

                    // 요금제
                    SectionTitle(tr('요금제 {0}', [c.plans.length])),
                    if (c.plans.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(tr('등록된 요금제가 없어요. 메시지로 문의해 보세요.'),
                            style: TextStyle(color: AppColors.textMuted)),
                      ),
                    for (final p in c.plans)
                      DarkCard(
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.title,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 16)),
                                  Text(p.priceLabel,
                                      style: TextStyle(
                                          color: AppColors.neon,
                                          fontWeight: FontWeight.w700)),
                                  if (p.description.isNotEmpty)
                                    Text(p.description,
                                        style: TextStyle(
                                            color: AppColors.textMuted)),
                                  if (p.refundPolicy.isNotEmpty)
                                    Text(tr('환불: {0}', [p.refundPolicy]),
                                        style: TextStyle(
                                            color: AppColors.textMuted,
                                            fontSize: 12)),
                                ],
                              ),
                            ),
                            if (canRequest)
                              FilledButton(
                                onPressed: () => _request(c, p),
                                child: Text(tr('이 요금제로 신청')),
                              ),
                          ],
                        ),
                      ),

                    // 공개 코칭 현황
                    SectionTitle(tr('코칭받는 사람 (공개) {0}', [d.publicLinks.length])),
                    if (d.publicLinks.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(tr('공개한 애슬릿이 없어요.'),
                            style: TextStyle(color: AppColors.textMuted)),
                      ),
                    if (d.publicLinks.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final l in d.publicLinks)
                            Chip(
                              avatar: NameAvatar(l.athleteName, radius: 12, userId: l.athleteId),
                              label: Text(l.athleteName),
                            ),
                        ],
                      ),

                    // 자격 · 후기
                    CoachReviewsSection(
                      coachId: c.profile.id,
                      myLink: widget.isCoachMode ? null : mine,
                      isOwner: isMe,
                      onChanged: _reload,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
