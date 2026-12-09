import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/coaching.dart';
import '../../services/coaching_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import '../../i18n/i18n.dart';
import '../../widgets/motion.dart';

/// 코치 > 요금제 관리 (설정에서 진입)
class CoachPlansScreen extends StatefulWidget {
  const CoachPlansScreen({super.key});

  @override
  State<CoachPlansScreen> createState() => _CoachPlansScreenState();
}

class _CoachPlansScreenState extends State<CoachPlansScreen> {
  late Future<List<CoachPlan>> _future = CoachingService.myPlans();

  void _reload() => setState(() => _future = CoachingService.myPlans());

  Future<void> _edit(CoachPlan? plan) async {
    final p = plan ??
        CoachPlan(coachId: '', title: '', price: 0, periodDays: 30);
    final title = TextEditingController(text: p.title);
    final price = TextEditingController(text: plan == null ? '' : '${p.price}');
    final period = TextEditingController(text: '${p.periodDays}');
    final desc = TextEditingController(text: p.description);
    final refund = TextEditingController(text: p.refundPolicy);
    var active = p.active;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(plan == null ? tr('요금제 추가') : tr('요금제 수정')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: title,
                    decoration: InputDecoration(
                        labelText: tr('이름'), hintText: tr('예) 1개월 온라인 코칭')),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: price,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          decoration: InputDecoration(
                              labelText: tr('가격 (원)'), hintText: tr('0이면 무료')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: period,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          decoration:
                              InputDecoration(labelText: tr('기간 (일)')),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: desc,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: tr('설명 (선택)'),
                      hintText: tr('예) 주 3회 영상 피드백 · 프로그램 매주 업데이트 · 메시지 상담'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: refund,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: tr('환불 규정 (선택)'),
                      hintText: tr('예) 시작 7일 이내 전액 환불, 이후 남은 기간 일할 계산'),
                    ),
                  ),
                  FadeIn(child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('공개')),
                    subtitle: Text(tr('끄면 새 신청자에게 보이지 않아요.')),
                    value: active,
                    onChanged: (v) => setLocal(() => active = v),
                  )),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('취소'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('저장'))),
          ],
        ),
      ),
    );

    final newTitle = title.text.trim();
    final newPrice = int.tryParse(price.text.trim()) ?? 0;
    final newPeriod = int.tryParse(period.text.trim()) ?? 30;
    final newDesc = desc.text;
    final newRefund = refund.text;
    refund.dispose();
    title.dispose();
    price.dispose();
    period.dispose();
    desc.dispose();
    if (ok != true || !mounted) return;

    if (newTitle.isEmpty) {
      showMessage(context, tr('요금제 이름을 입력해 주세요.'));
      return;
    }
    if (newPeriod < 1 || newPeriod > 366) {
      showMessage(context, tr('기간은 1~366일로 입력해 주세요.'));
      return;
    }
    p
      ..title = newTitle
      ..price = newPrice
      ..periodDays = newPeriod
      ..description = newDesc
      ..refundPolicy = newRefund
      ..active = active;
    try {
      await CoachingService.savePlan(p);
      if (mounted) showMessage(context, tr('저장했어요.'));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, tr('저장하지 못했어요: {0}', [e]));
    }
  }

  Future<void> _delete(CoachPlan p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('요금제 삭제')),
        content: Text(tr('"{0}"을(를) 삭제할까요?\n이미 이 요금제로 코칭 중인 애슬릿의 결제 기록은 남아요.\n새 신청만 막으려면 삭제 대신 "공개"를 끄세요.', [p.title])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('삭제'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CoachingService.deletePlan(p.id!);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, tr('삭제하지 못했어요: {0}', [e]));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('요금제 관리'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(null),
        backgroundColor: AppColors.neon,
        foregroundColor: AppColors.onNeon,
        icon: const Icon(Icons.add),
        label: Text(tr('요금제 추가')),
      ),
      body: FutureBuilder<List<CoachPlan>>(
        future: _future,
        builder: (context, snap) {
          // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const LoadingView();
          }
          if (snap.hasError) {
            return ErrorRetry(error: snap.error!, onRetry: _reload);
          }
          final plans = snap.data!;
          if (plans.isEmpty) {
            return EmptyState(
              icon: Icons.sell_rounded,
              title: tr('요금제가 없어요'),
              subtitle: tr('요금제를 만들면 코치 프로필에 표시되고,\n애슬릿이 요금제를 골라 신청할 수 있어요.'),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              MaxWidth(
                width: 640,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final p in plans)
                      DarkCard(
                        onTap: () => _edit(p),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(p.title,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 16)),
                                      ),
                                      if (!p.active) ...[
                                        const SizedBox(width: 8),
                                        Text(tr('비공개'),
                                            style: TextStyle(
                                                color: AppColors.textMuted)),
                                      ],
                                    ],
                                  ),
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
                            IconButton(
                              tooltip: tr('삭제'),
                              onPressed: () => _delete(p),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        tr('베타 기간에는 앱 안 결제가 없어요. 요금제는 안내용으로 표시되고, 결제는 애슬릿과 직접 진행해 주세요.'),
                        style: TextStyle(
                            color: AppColors.textMuted, fontSize: 12),
                      ),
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
