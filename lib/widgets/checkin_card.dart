import 'package:flutter/material.dart';

import '../models/body.dart';
import '../models/program.dart' show fmtNum;
import '../screens/athlete/checkin_screen.dart';
import '../screens/athlete/my_body_screen.dart';
import '../services/body_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import '../i18n/i18n.dart';
import '../services/units.dart';

/// 애슬릿 > 오늘 운동 탭 맨 위: 오늘 체크인 요약 (+ 신체 정보 입력 안내)
class CheckinCard extends StatefulWidget {
  const CheckinCard({super.key});

  @override
  State<CheckinCard> createState() => _CheckinCardState();
}

class _CheckinCardState extends State<CheckinCard> {
  DailyCheckin? _today;
  NutritionTarget? _target;
  bool _bodyEmpty = false;
  bool _loaded = false;

  DateTime get _day {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await BodyService.checkin(_day);
      final targets = await BodyService.myTargets();
      final body = await BodyService.body();
      final perf = await BodyService.perf();
      if (!mounted) return;
      setState(() {
        _today = c;
        _target = targets.isEmpty ? null : targets.first;
        _bodyEmpty = body.isEmpty && perf.isEmpty;
        _loaded = true;
      });
    } catch (_) {
      // 체크인 카드는 부가 기능이라 실패해도 조용히 숨김
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _open() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CheckinScreen(day: _day)),
    );
    if (changed == true) _load();
  }

  Future<void> _openBody() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const MyBodyScreen()));
    _load();
  }

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.bg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text, style: const TextStyle(fontSize: 13)),
      );

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final c = _today;
    final t = _target;
    final done = c != null && !c.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DarkCard(
          onTap: _open,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(done ? Icons.check_circle_rounded : Icons.wb_sunny_rounded,
                      color: done ? AppColors.neon : AppColors.neonSoft),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(done ? tr('오늘 체크인') : tr('오늘 체크인을 해 주세요'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  ),
                  Text(done ? tr('수정') : tr('기록하기'),
                      style: TextStyle(color: AppColors.neon)),
                  Icon(Icons.chevron_right, color: AppColors.neon),
                ],
              ),
              const SizedBox(height: 8),
              if (c == null || !done)
                Text(tr('아침 공복 체중 · 수면 · 컨디션 · 식단'),
                    style: TextStyle(color: AppColors.textMuted))
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (c.weightKg != null) _pill('⚖️ ${fmtBody(c.weightKg)}'),
                    if (c.sleepHours != null) _pill(tr('😴 {0}시간', [fmtNum(c.sleepHours)])),
                    if (c.condition != null) _pill(tr('컨디션 {0}', [conditionLabels[c.condition!]])),
                    if (c.soreness != null) _pill(tr('근육통 {0}', [sorenessLabels[c.soreness!]])),
                    if (c.kcal != null) _pill('🍽 ${c.kcal}kcal'),
                  ],
                ),
              if (t != null && !t.isEmpty) ...[
                const SizedBox(height: 10),
                Text(tr('코치 식단 목표 · {0}', [t.summary]),
                    style: TextStyle(color: AppColors.neonSoft, fontSize: 13)),
                if (t.kcal != null && t.kcal! > 0 && c != null && c.kcal != null) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (c.kcal! / t.kcal!).clamp(0.0, 1.0).toDouble(),
                      minHeight: 6,
                      backgroundColor: AppColors.bg,
                      color: c.kcal! > t.kcal! * 1.1 ? AppColors.danger : AppColors.neon,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (_bodyEmpty)
          DarkCard(
            onTap: _openBody,
            child: Row(
              children: [
                Icon(Icons.person_search_rounded, color: AppColors.neonSoft),
                SizedBox(width: 10),
                Expanded(
                  child: Text(tr('키·체중·운동 경력·1RM을 입력하면\n코치가 프로그램을 더 정확하게 짤 수 있어요.'),
                      style: TextStyle(fontSize: 13)),
                ),
                Icon(Icons.chevron_right, color: AppColors.textMuted),
              ],
            ),
          ),
      ],
    );
  }
}
