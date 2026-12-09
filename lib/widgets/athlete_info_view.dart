import 'package:flutter/material.dart';

import '../models/body.dart';
import '../models/program.dart' show fmtDate, fmtNum;
import '../services/body_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import 'line_chart.dart';
import 'neon_widgets.dart';
import 'num_field.dart';
import 'rpe_gap_chip.dart';
import '../i18n/i18n.dart';
import '../screens/report_screen.dart';
import '../services/units.dart';
import 'motion.dart';

/// 코치 > 애슬릿 상세 > '애슬릿 정보' 탭
/// 신체 정보 · 1RM · 식단 목표(코치가 설정) · 최근 체크인
class AthleteInfoView extends StatefulWidget {
  const AthleteInfoView({
    super.key,
    required this.athleteId,
    required this.athleteName,
    this.readOnly = false,
  });

  final String athleteId;
  final String athleteName;
  final bool readOnly; // 종료된 코칭이면 식단 목표 수정 불가

  @override
  State<AthleteInfoView> createState() => _AthleteInfoViewState();
}

class _Data {
  _Data(this.body, this.perf, this.target, this.checkins, this.rpe);
  final AthleteBody body;
  final List<PerfRecord> perf;
  final NutritionTarget? target;
  final List<DailyCheckin> checkins; // 최근 90일 (최신 순)
  final RpeGap? rpe;
}

class _AthleteInfoViewState extends State<AthleteInfoView> {
  late Future<_Data> _future = _fetch();
  String? _liftGroup; // 그래프로 볼 종목

  Future<_Data> _fetch() async {
    final id = widget.athleteId;
    final body = await BodyService.body(id);
    final perf = await BodyService.perf(id);
    final target = await BodyService.targetFor(id);
    final checkins = await BodyService.recentCheckins(athleteId: id, days: 90);
    final rpe = await BodyService.rpeGap(id);
    return _Data(body, perf, target, checkins, rpe);
  }

  Future<void> _reload() async {
    setState(() => _future = _fetch());
    await _future;
  }

  /// 식단 목표 설정 (탄단지 g + kcal)
  Future<void> _editTarget(NutritionTarget? cur) async {
    final carbs = TextEditingController(text: numText(cur?.carbsG));
    final protein = TextEditingController(text: numText(cur?.proteinG));
    final fat = TextEditingController(text: numText(cur?.fatG));
    final kcal = TextEditingController(text: numText(cur?.kcal));
    final memo = TextEditingController(text: cur?.memo ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final calc = macroKcal(parseInt(carbs.text), parseInt(protein.text), parseInt(fat.text));
        return AlertDialog(
          title: Text(tr('{0}님 식단 목표', [widget.athleteName])),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr('하루 기준이에요. 애슬릿 체크인 화면에 목표 대비 막대로 보여요.'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                          child: NumField(
                              controller: carbs,
                              label: tr('탄수화물'),
                              suffix: 'g',
                              decimal: false,
                              onChanged: (_) => setLocal(() {}))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: NumField(
                              controller: protein,
                              label: tr('단백질'),
                              suffix: 'g',
                              decimal: false,
                              onChanged: (_) => setLocal(() {}))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: NumField(
                              controller: fat,
                              label: tr('지방'),
                              suffix: 'g',
                              decimal: false,
                              onChanged: (_) => setLocal(() {}))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  NumField(controller: kcal, label: tr('하루 칼로리'), suffix: 'kcal', decimal: false),
                  if (calc != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => setLocal(() => kcal.text = '$calc'),
                        icon: const Icon(Icons.calculate_rounded, size: 18),
                        label: Text(tr('탄단지로 계산: 약 {0} kcal 넣기', [calc])),
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: memo,
                    maxLength: 500,
                    maxLines: 2,
                    decoration: InputDecoration(
                        labelText: tr('메모 (선택)'), hintText: tr('예) 훈련일 기준, 휴식일은 탄수 -100g')),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (cur != null)
              TextButton(
                onPressed: () {
                  for (final c in [carbs, protein, fat, kcal]) {
                    c.clear();
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(tr('목표 삭제'), style: TextStyle(color: AppColors.danger)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('저장'))),
          ],
        );
      }),
    );

    if (ok == true) {
      final t = NutritionTarget(
        carbsG: parseInt(carbs.text),
        proteinG: parseInt(protein.text),
        fatG: parseInt(fat.text),
        kcal: parseInt(kcal.text),
        memo: memo.text,
      );
      try {
        await BodyService.saveTarget(widget.athleteId, t);
        if (mounted) {
          showMessage(context, t.isEmpty ? tr('식단 목표를 지웠어요.') : tr('식단 목표를 보냈어요.'));
          _reload();
        }
      } catch (e) {
        if (mounted) showMessage(context, friendlyError(e));
      }
    }
    for (final c in [carbs, protein, fat, kcal, memo]) {
      c.dispose();
    }
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            SizedBox(
                width: 72,
                child: Text(k, style: TextStyle(color: AppColors.textMuted))),
            Expanded(child: Text(v.isEmpty ? '-' : v)),
          ],
        ),
      );

  Widget _checkinRow(DailyCheckin c, NutritionTarget? t) {
    final overKcal = t?.kcal != null && c.kcal != null && c.kcal! > t!.kcal! * 1.1;
    final underKcal = t?.kcal != null && c.kcal != null && c.kcal! < t!.kcal! * 0.9;
    final parts = <String>[
      if (c.sleepHours != null) tr('수면 {0}h', [fmtNum(c.sleepHours)]),
      if (c.condition != null) tr('컨디션 {0}', [conditionLabels[c.condition!]]),
      if (c.soreness != null) tr('근육통 {0}', [sorenessLabels[c.soreness!]]),
    ];
    final meal = [
      if (c.carbsG != null) tr('탄 {0}', [c.carbsG]),
      if (c.proteinG != null) tr('단 {0}', [c.proteinG]),
      if (c.fatG != null) tr('지 {0}', [c.fatG]),
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.neonSoft.withValues(alpha: 0.12))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(fmtDate(c.day),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (parts.isNotEmpty) Text(parts.join(' · '), style: const TextStyle(fontSize: 13)),
                if (c.hasMeal)
                  Text(
                    '${c.kcal != null ? '${c.kcal}kcal' : ''}'
                    '${meal.isNotEmpty ? '${c.kcal != null ? ' ($meal)' : meal}' : ''}',
                    style: TextStyle(
                        fontSize: 13,
                        color: overKcal
                            ? AppColors.danger
                            : underKcal
                                ? AppColors.warn
                                : AppColors.neonSoft),
                  ),
                if (c.memo.isNotEmpty)
                  Text('“${c.memo}”',
                      style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ],
            ),
          ),
          SizedBox(
            width: 64,
            child: Text(fmtBody(c.weightKg),
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Data>(
      future: _future,
      builder: (context, snap) {
        // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
          return const LoadingView();
        }
        if (snap.hasError) return ErrorRetry(error: snap.error!, onRetry: _reload);
        final d = snap.data!;
        final latest = latestPerf(d.perf);
        final cutoff = DateTime.now().subtract(const Duration(days: 14));
        final recent = d.checkins.where((c) => c.day.isAfter(cutoff)).toList();
        final weights = recent.where((c) => c.weightKg != null).toList();
        final weightPoints = [
          for (final c in d.checkins.reversed)
            if (c.weightKg != null) ChartPoint(c.day, c.weightKg!)
        ];
        final group = _liftGroup ?? (latest.isEmpty ? null : latest.first.groupKey);
        // 그래프: 실제 1RM (없으면 예상 1RM)
        final hasActual = d.perf.any((r) => r.groupKey == group && !r.isEstimated);
        final liftPoints = [
          for (final r in d.perf)
            if (r.groupKey == group && r.isEstimated != hasActual)
              ChartPoint(r.recordedOn, r.valueKg)
        ];
        String? weightTrend;
        if (weights.length >= 2) {
          final diff = weights.first.weightKg! - weights.last.weightKg!;
          final sign = diff > 0 ? '+' : '';
          weightTrend = tr('최근 {0}회 기록: {1} → {2} ({3}{4})', [weights.length, fmtBody(weights.last.weightKg, unit: false), fmtBody(weights.first.weightKg), sign, fmtBody(diff)]);
        }

        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (d.rpe != null && d.rpe!.enough) RpeGapCard(d.rpe!),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => GrowthReportScreen(
                              athleteId: widget.athleteId,
                              athleteName: widget.athleteName))),
                      icon: const Icon(Icons.trending_up_rounded),
                      label: Text(tr('성장 리포트 보기 (주간·월간)')),
                    ),
                    SectionTitle(tr('신체 정보')),
                    DarkCard(
                      child: d.body.isEmpty
                          ? Text(tr('애슬릿이 아직 입력하지 않았어요.'),
                              style: TextStyle(color: AppColors.textMuted))
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _kv(tr('성별'), d.body.sexLabel),
                                _kv(tr('키'), d.body.heightCm == null ? '' : '${fmtNum(d.body.heightCm)}cm'),
                                _kv(tr('체중'), fmtBody(d.body.weightKg)),
                                _kv(tr('경력'), d.body.experienceLabel),
                                _kv(tr('목표'), d.body.goal),
                              ],
                            ),
                    ),
                    SectionTitle(tr('운동 퍼포먼스 (1RM)')),
                    DarkCard(
                      child: latest.isEmpty
                          ? Text(tr('애슬릿이 아직 입력하지 않았어요.'),
                              style: TextStyle(color: AppColors.textMuted))
                          : Column(
                              children: [
                                for (final r in latest)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 5),
                                    child: Row(
                                      children: [
                                        Expanded(child: Text(r.liftName)),
                                        Text(
                                            r.isEstimated
                                                ? tr('실제 기록 없음')
                                                : tr('{0}{1}', [r.source == 'auto' ? tr('자동 · ') : '', fmtDate(r.recordedOn)]),
                                            style: TextStyle(
                                                color: AppColors.textMuted, fontSize: 12)),
                                        const SizedBox(width: 12),
                                        SizedBox(
                                          width: 72,
                                          child: Text(r.isEstimated ? '-' : r.valueLabel,
                                              textAlign: TextAlign.right,
                                              style: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  color: AppColors.neon)),
                                        ),
                                        SizedBox(
                                          width: 92,
                                          child: Builder(builder: (_) {
                                            final est = latestEstimatedOf(d.perf, r.groupKey);
                                            return Text(
                                                est == null ? '' : tr('예상 {0}', [est.valueLabel]),
                                                textAlign: TextAlign.right,
                                                style: TextStyle(
                                                    color: AppColors.textSub, fontSize: 12));
                                          }),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    if (latest.isNotEmpty) ...[
                      SectionTitle(tr('퍼포먼스 변화')),
                      DarkCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final r in latest)
                                  ChoiceChip(
                                    label: Text(r.liftName),
                                    selected: r.groupKey == group,
                                    showCheckmark: false,
                                    onSelected: (_) => setState(() => _liftGroup = r.groupKey),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SimpleLineChart(points: liftPoints),
                          ],
                        ),
                      ),
                    ],
                    SectionTitle(tr('공복 체중 변화 (90일)')),
                    DarkCard(child: SimpleLineChart(points: weightPoints)),
                    SectionTitle(
                      tr('식단 목표'),
                      trailing: widget.readOnly
                          ? null
                          : TextButton.icon(
                              onPressed: () => _editTarget(d.target),
                              icon: Icon(d.target == null ? Icons.add : Icons.edit_rounded),
                              label: Text(d.target == null ? trBoth('설정', 'Set') : tr('수정')), // i18n-ignore
                            ),
                    ),
                    DarkCard(
                      onTap: widget.readOnly ? null : () => _editTarget(d.target),
                      child: d.target == null
                          ? Text(tr('하루 탄단지·칼로리 목표를 정해 주면 애슬릿이 체크인할 때 비교해서 볼 수 있어요.'),
                              style: TextStyle(color: AppColors.textMuted))
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(d.target!.summary,
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                if (d.target!.memo.isNotEmpty)
                                  Text(d.target!.memo,
                                      style: TextStyle(color: AppColors.textMuted)),
                              ],
                            ),
                    ),
                    SectionTitle(tr('최근 체크인 (14일)')),
                    DarkCard(
                      child: recent.isEmpty
                          ? Text(tr('최근 체크인 기록이 없어요.'),
                              style: TextStyle(color: AppColors.textMuted))
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (weightTrend != null)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Text('⚖️ $weightTrend',
                                        style: TextStyle(
                                            color: AppColors.neonSoft, fontWeight: FontWeight.w700)),
                                  ),
                                for (final c in recent) _checkinRow(c, d.target),
                                if (d.target?.kcal != null)
                                  Padding(
                                    padding: EdgeInsets.only(top: 8),
                                    child: Text(tr('칼로리 색: 목표보다 10% 이상 많으면 빨강, 적으면 주황'),
                                        style: TextStyle(color: AppColors.textMuted, fontSize: 11)),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
