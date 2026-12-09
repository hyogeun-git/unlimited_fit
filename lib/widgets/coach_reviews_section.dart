import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../models/coaching.dart';
import '../models/program.dart';
import '../services/review_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import 'neon_widgets.dart';
import 'trust_badges.dart';
import 'motion.dart';

/// 코치 프로필 아래: 인증된 자격 + 후기 (쓰기 · 수정 · 코치 답글)
class CoachReviewsSection extends StatefulWidget {
  const CoachReviewsSection({
    super.key,
    required this.coachId,
    this.myLink,
    this.isOwner = false,
    this.onChanged,
  });

  final String coachId;

  /// 애슬릿으로서 이 코치와의 코칭 (후기 쓰기용)
  final CoachingLink? myLink;

  /// 내 프로필이면 답글 달기
  final bool isOwner;

  /// 후기를 쓰거나 지웠을 때 (평점 새로고침)
  final VoidCallback? onChanged;

  @override
  State<CoachReviewsSection> createState() => _CoachReviewsSectionState();
}

class _SectionData {
  _SectionData(this.certs, this.reviews, this.mine);
  final List<CoachCert> certs;
  final List<CoachReview> reviews;
  final MyReview? mine;
}

class _CoachReviewsSectionState extends State<CoachReviewsSection> {
  late Future<_SectionData> _future = _fetch();
  bool _showAll = false;

  bool get _canWrite =>
      widget.myLink != null && (widget.myLink!.isActive || widget.myLink!.isEnded);

  Future<_SectionData> _fetch() async {
    final certs = await ReviewService.certsOf(widget.coachId);
    final reviews = await ReviewService.reviewsOf(widget.coachId);
    MyReview? mine;
    if (_canWrite) mine = await ReviewService.myReview(widget.myLink!.id);
    return _SectionData(certs, reviews, mine);
  }

  void _reload() {
    setState(() => _future = _fetch());
    widget.onChanged?.call();
  }

  Future<void> _write(MyReview? mine) async {
    var rating = mine?.rating ?? 5;
    var anonymous = mine?.anonymous ?? false;
    final body = TextEditingController(text: mine?.body ?? '');
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(mine == null ? tr('후기 쓰기') : tr('후기 수정')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: StarRating(
                      value: rating, size: 36, onChanged: (v) => setD(() => rating = v)),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: body,
                  maxLines: 5,
                  maxLength: 1000,
                  decoration: InputDecoration(
                    hintText: tr('코칭을 받아 보니 어땠나요? (선택)\n예) 피드백이 빠르고 자세해요. 3개월 만에 스쿼트 +20kg!'),
                  ),
                ),
                FadeIn(child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('익명으로 쓰기')),
                  subtitle: Text(tr('다른 사람에게 이름이 보이지 않아요. (코치는 알 수 있어요)'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                  value: anonymous,
                  onChanged: (v) => setD(() => anonymous = v),
                )),
              ],
            ),
          ),
          actions: [
            if (mine != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'delete'),
                child: Text(tr('삭제'), style: TextStyle(color: AppColors.danger)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('취소'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: Text(tr('저장'))),
          ],
        ),
      ),
    );
    final text = body.text;
    body.dispose();
    if (action == null || !mounted) return;
    try {
      if (action == 'delete') {
        await ReviewService.delete(mine!.id);
        if (mounted) showMessage(context, tr('후기를 삭제했어요.'));
      } else {
        await ReviewService.save(
          linkId: widget.myLink!.id,
          coachId: widget.coachId,
          rating: rating,
          body: text,
          anonymous: anonymous,
          existingId: mine?.id,
        );
        if (mounted) showMessage(context, tr('후기를 저장했어요. 고마워요!'));
      }
      _reload();
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      showMessage(
          context,
          msg.contains('row-level security') || msg.contains('42501') // i18n-ignore
              ? tr('코치에게 프로그램을 받은 뒤에 후기를 쓸 수 있어요.')
              : friendlyError(e));
    }
  }

  Future<void> _reply(CoachReview r) async {
    final c = TextEditingController(text: r.reply ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('답글')),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: c,
            maxLines: 4,
            maxLength: 1000,
            decoration: InputDecoration(
              hintText: tr('후기에 감사 인사나 답변을 남겨 보세요. (비우면 답글 삭제)'),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('저장'))),
        ],
      ),
    );
    final text = c.text;
    c.dispose();
    if (ok != true || !mounted) return;
    try {
      await ReviewService.reply(r.id, text);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_SectionData>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return const SizedBox.shrink(); // SQL 실행 전이면 숨김
        if (!snap.hasData) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: InfinityLoader()),
          );
        }
        final d = snap.data!;
        final avg = d.reviews.isEmpty
            ? null
            : d.reviews.map((r) => r.rating).reduce((a, b) => a + b) / d.reviews.length;
        final shown = _showAll ? d.reviews : d.reviews.take(5).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (d.certs.isNotEmpty) ...[
              SectionTitle(tr('인증된 자격')),
              DarkCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final c in d.certs)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Icon(Icons.verified_rounded, color: AppColors.neon, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                  c.issuer.isEmpty ? c.title : '${c.title} · ${c.issuer}',
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 4),
                    Text(tr('언리미티드 핏 운영팀이 자격증 사진을 확인했어요.'),
                        style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
            SectionTitle(tr('후기 {0}', [d.reviews.length])),
            if (avg != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Text(fmtNum((avg * 10).round() / 10),
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                    const SizedBox(width: 8),
                    StarRating(value: avg.round(), size: 22),
                    const SizedBox(width: 6),
                    Text(tr('({0}개)', [d.reviews.length]),
                        style: TextStyle(color: AppColors.textMuted)),
                  ],
                ),
              ),
            if (_canWrite)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton.icon(
                  onPressed: () => _write(d.mine),
                  icon: Icon(d.mine == null ? Icons.rate_review_rounded : Icons.edit_rounded),
                  label: Text(d.mine == null ? tr('이 코치 후기 쓰기') : tr('내 후기 수정')),
                ),
              ),
            if (d.reviews.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(tr('아직 후기가 없어요.'),
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            for (final r in shown) _reviewCard(r),
            if (d.reviews.length > 5 && !_showAll)
              TextButton(
                onPressed: () => setState(() => _showAll = true),
                child: Text(tr('후기 모두 보기 ({0})', [d.reviews.length])),
              ),
          ],
        );
      },
    );
  }

  Widget _reviewCard(CoachReview r) {
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StarRating(value: r.rating, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  r.author == null || r.author!.isEmpty ? tr('익명 애슬릿') : r.author!,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              if (r.isMine)
                Text(tr('내 후기'),
                    style: TextStyle(color: AppColors.neon, fontSize: 12)),
              const SizedBox(width: 6),
              Text(fmtDate(r.createdAt),
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
            ],
          ),
          if (r.body.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(r.body),
          ],
          if (r.reply != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('↳ 코치 답글'),
                      style: TextStyle(
                          color: AppColors.neon, fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(r.reply!),
                ],
              ),
            ),
          ],
          if (widget.isOwner)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _reply(r),
                icon: const Icon(Icons.reply_rounded, size: 18),
                label: Text(r.reply == null ? tr('답글 달기') : tr('답글 수정')),
              ),
            ),
        ],
      ),
    );
  }
}
