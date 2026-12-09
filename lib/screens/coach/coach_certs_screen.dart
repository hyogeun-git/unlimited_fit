import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../i18n/i18n.dart';
import '../../services/review_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import '../../widgets/motion.dart';

/// 설정 > 자격 인증: 자격증 사진을 올리면 운영팀이 확인 후 "인증 코치" 배지
class CoachCertsScreen extends StatefulWidget {
  const CoachCertsScreen({super.key});

  @override
  State<CoachCertsScreen> createState() => _CoachCertsScreenState();
}

class _CoachCertsScreenState extends State<CoachCertsScreen> {
  late Future<List<CoachCert>> _future = ReviewService.myCerts();

  void _reload() => setState(() => _future = ReviewService.myCerts());

  Future<void> _add() async {
    final title = TextEditingController();
    final issuer = TextEditingController();
    XFile? image;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(tr('자격증 등록')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: title,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: tr('자격 이름'),
                    hintText: tr('예) 생활스포츠지도사 2급 (보디빌딩) / NSCA-CSCS'),
                  ),
                ),
                TextField(
                  controller: issuer,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: tr('발급 기관 (선택)'),
                    hintText: tr('예) 국민체육진흥공단 / NSCA'),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final f = await ReviewService.pickCertImage();
                    if (f != null) setD(() => image = f);
                  },
                  icon: Icon(image == null ? Icons.add_photo_alternate_rounded : Icons.check_circle_rounded),
                  label: Text(image == null ? tr('자격증 사진 선택') : tr('사진 선택됨 · {0}', [image!.name])),
                ),
                const SizedBox(height: 8),
                Text(tr('자격증 사진은 운영팀만 볼 수 있어요. 확인되면 프로필에 "인증 코치" 배지와 자격 이름이 표시돼요.'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('인증 요청'))),
          ],
        ),
      ),
    );
    final t = title.text.trim();
    final i = issuer.text.trim();
    title.dispose();
    issuer.dispose();
    if (ok != true || !mounted) return;
    if (t.isEmpty) {
      showMessage(context, tr('자격 이름을 적어 주세요.'));
      return;
    }
    if (image == null) {
      showMessage(context, tr('확인할 수 있게 자격증 사진을 같이 올려 주세요.'));
      return;
    }
    try {
      await ReviewService.addCert(t, i, image);
      if (mounted) showMessage(context, tr('인증을 요청했어요. 확인되면 배지가 붙어요.'));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _delete(CoachCert c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('자격 삭제')),
        content: Text(tr('"{0}"을(를) 삭제할까요? 인증된 자격이면 배지도 사라져요.', [c.title])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('삭제'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ReviewService.deleteCert(c);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('자격 인증'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        backgroundColor: AppColors.neon,
        foregroundColor: AppColors.onNeon,
        icon: const Icon(Icons.add),
        label: Text(tr('자격증 등록')),
      ),
      body: FutureBuilder<List<CoachCert>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) return ErrorRetry(error: snap.error!, onRetry: _reload);
          if (!snap.hasData) return const LoadingView();
          final list = snap.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              MaxWidth(
                width: 560,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DarkCard(
                      child: Row(
                        children: [
                          Icon(Icons.verified_rounded, color: AppColors.neon, size: 30),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              tr('자격증을 올리면 운영팀이 확인한 뒤 프로필과 코치 목록에 "인증 코치" 배지가 붙어요. 처음 보는 애슬릿도 믿고 신청할 수 있어요.'),
                              style: TextStyle(color: AppColors.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(tr('아직 등록한 자격증이 없어요.'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textMuted)),
                      ),
                    for (final c in list)
                      DarkCard(
                        child: Row(
                          children: [
                            Icon(
                              c.status == 'approved'
                                  ? Icons.verified_rounded
                                  : c.status == 'rejected'
                                      ? Icons.error_outline_rounded
                                      : Icons.hourglass_top_rounded,
                              color: c.status == 'approved'
                                  ? AppColors.neon
                                  : c.status == 'rejected'
                                      ? AppColors.danger
                                      : AppColors.warn,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(c.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                                  if (c.issuer.isNotEmpty)
                                    Text(c.issuer,
                                        style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
                                  Text(c.statusLabel,
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: c.status == 'approved'
                                              ? AppColors.neon
                                              : c.status == 'rejected'
                                                  ? AppColors.danger
                                                  : AppColors.warn)),
                                  if (c.adminNote != null && c.adminNote!.isNotEmpty)
                                    Text(c.adminNote!,
                                        style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: tr('삭제'),
                              onPressed: () => _delete(c),
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                          ],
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
