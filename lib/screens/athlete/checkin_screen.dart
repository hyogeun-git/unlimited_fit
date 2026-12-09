import 'package:flutter/material.dart';

import '../../models/body.dart';
import '../../models/program.dart';
import '../../services/body_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import '../../widgets/num_field.dart';
import '../../i18n/i18n.dart';
import '../../services/units.dart';
import '../../widgets/motion.dart';

/// 애슬릿 > 데일리 체크인 (공복 체중 · 수면 · 컨디션 · 근육통 · 식단 · 메모)
class CheckinScreen extends StatefulWidget {
  const CheckinScreen({super.key, required this.day});

  final DateTime day;

  @override
  State<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends State<CheckinScreen> {
  late DateTime _day = DateTime(widget.day.year, widget.day.month, widget.day.day);
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  Object? _error;
  List<NutritionTarget> _targets = [];

  final _weight = TextEditingController();
  final _sleep = TextEditingController();
  final _carbs = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  final _kcal = TextEditingController();
  final _memo = TextEditingController();
  int? _condition;
  int? _soreness;

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_weight, _sleep, _carbs, _protein, _fat, _kcal, _memo]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final c = await BodyService.checkin(_day);
      final targets = await BodyService.myTargets();
      if (!mounted) return;
      _weight.text = numText(Units.dispBody(c?.weightKg));
      _sleep.text = numText(c?.sleepHours);
      _carbs.text = numText(c?.carbsG);
      _protein.text = numText(c?.proteinG);
      _fat.text = numText(c?.fatG);
      _kcal.text = numText(c?.kcal);
      _memo.text = c?.memo ?? '';
      setState(() {
        _condition = c?.condition;
        _soreness = c?.soreness;
        _targets = targets;
        _dirty = false;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  // 입력할 때마다 다시 그려서 목표 대비 막대·kcal 계산을 바로 갱신
  void _touch() => setState(() => _dirty = true);

  DailyCheckin _current() => DailyCheckin(
        day: _day,
        weightKg: Units.toKg(parseDouble(_weight.text)) == null ? null : (Units.toKg(parseDouble(_weight.text))! * 10).round() / 10,
        sleepHours: parseDouble(_sleep.text),
        condition: _condition,
        soreness: _soreness,
        carbsG: parseInt(_carbs.text),
        proteinG: parseInt(_protein.text),
        fatG: parseInt(_fat.text),
        kcal: parseInt(_kcal.text),
        memo: _memo.text,
      );

  int? get _macroKcal =>
      macroKcal(parseInt(_carbs.text), parseInt(_protein.text), parseInt(_fat.text));

  Future<void> _save() async {
    final c = _current();
    if (c.weightKg != null && (c.weightKg! < 20 || c.weightKg! > 400)) {
      showMessage(context, tr('체중을 확인해 주세요.'));
      return;
    }
    if (c.sleepHours != null && c.sleepHours! > 24) {
      showMessage(context, tr('수면 시간은 24시간 이하로 적어 주세요.'));
      return;
    }
    setState(() => _saving = true);
    try {
      await BodyService.saveCheckin(c);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _dirty = false;
      });
      showMessage(context, c.isEmpty ? tr('이 날 기록을 지웠어요.') : tr('저장했어요.'));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, friendlyError(e));
    }
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('저장하지 않은 기록')),
        content: Text(tr('저장하지 않고 나갈까요?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('계속 입력'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('나가기'))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _moveDay(int delta) async {
    final next = DateTime(_day.year, _day.month, _day.day + delta);
    if (next.isAfter(_today)) return;
    if (!await _confirmLeave()) return;
    setState(() => _day = next);
    _load();
  }

  Widget _scale({
    required String title,
    required List<String> labels,
    required int? value,
    required ValueChanged<int?> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var i = 1; i <= 5; i++)
              ChoiceChip(
                label: Text(labels[i]),
                selected: value == i,
                showCheckmark: false,
                onSelected: (sel) {
                  onChanged(sel ? i : null);
                  _touch();
                },
              ),
          ],
        ),
      ],
    );
  }

  /// 목표 대비 진행 막대
  Widget _progress(String label, int? got, int? goal, String unit) {
    if (goal == null || goal == 0) return const SizedBox.shrink();
    final v = got ?? 0;
    final ratio = (v / goal).clamp(0.0, 1.0).toDouble();
    final over = v > goal * 1.1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(width: 36, child: Text(label, style: const TextStyle(fontSize: 13))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 8,
                backgroundColor: AppColors.bg,
                color: over ? AppColors.danger : AppColors.neon,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 110,
            child: Text('$v / $goal$unit',
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: 12,
                    color: over ? AppColors.danger : AppColors.textMuted)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isToday = _day == _today;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('데일리 체크인')),
          actions: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: FilledButton(
                onPressed: (_saving || _loading) ? null : _save,
                child: Text(_saving ? tr('저장 중…') : tr('저장')),
              ),
            ),
          ],
        ),
        body: _error != null
            ? ErrorRetry(error: _error!, onRetry: _load)
            : _loading
                ? const LoadingView()
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
                    children: [
                      MaxWidth(
                        width: 560,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                    onPressed: () => _moveDay(-1),
                                    icon: const Icon(Icons.chevron_left)),
                                Expanded(
                                  child: Text(
                                    isToday ? tr('오늘 {0}', [fmtDate(_day)]) : fmtDate(_day),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 20, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                IconButton(
                                    onPressed: isToday ? null : () => _moveDay(1),
                                    icon: const Icon(Icons.chevron_right)),
                              ],
                            ),
                            SectionTitle(tr('몸 상태')),
                            DarkCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: NumField(
                                          controller: _weight,
                                          label: tr('아침 공복 체중'),
                                          suffix: Units.w,
                                          onChanged: (_) => _touch(),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: NumField(
                                          controller: _sleep,
                                          label: tr('수면 시간'),
                                          suffix: tr('시간'),
                                          hint: tr('예) 7.5'),
                                          onChanged: (_) => _touch(),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  _scale(
                                    title: tr('컨디션'),
                                    labels: conditionLabels,
                                    value: _condition,
                                    onChanged: (v) => setState(() => _condition = v),
                                  ),
                                  const SizedBox(height: 14),
                                  _scale(
                                    title: tr('근육통 · 피로'),
                                    labels: sorenessLabels,
                                    value: _soreness,
                                    onChanged: (v) => setState(() => _soreness = v),
                                  ),
                                ],
                              ),
                            ),
                            SectionTitle(tr('식단')),
                            DarkCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: NumField(
                                          controller: _carbs,
                                          label: tr('탄수화물'),
                                          suffix: 'g',
                                          decimal: false,
                                          onChanged: (_) => _touch(),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: NumField(
                                          controller: _protein,
                                          label: tr('단백질'),
                                          suffix: 'g',
                                          decimal: false,
                                          onChanged: (_) => _touch(),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: NumField(
                                          controller: _fat,
                                          label: tr('지방'),
                                          suffix: 'g',
                                          decimal: false,
                                          onChanged: (_) => _touch(),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  NumField(
                                    controller: _kcal,
                                    label: tr('하루 전체 칼로리'),
                                    suffix: 'kcal',
                                    decimal: false,
                                    onChanged: (_) => _touch(),
                                  ),
                                  if (_macroKcal != null)
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: TextButton.icon(
                                        onPressed: () {
                                          _kcal.text = '$_macroKcal';
                                          _touch();
                                        },
                                        icon: const Icon(Icons.calculate_rounded, size: 18),
                                        label: Text(tr('탄단지로 계산: 약 {0} kcal 넣기', [_macroKcal])),
                                      ),
                                    ),
                                  for (final t in _targets) ...[
                                    const Divider(height: 24),
                                    Text(tr('{0} 코치 목표', [t.coachName]),
                                        style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.neonSoft)),
                                    const SizedBox(height: 8),
                                    _progress('kcal', parseInt(_kcal.text), t.kcal, 'kcal'),
                                    _progress(tr('탄'), parseInt(_carbs.text), t.carbsG, 'g'),
                                    _progress(tr('단'), parseInt(_protein.text), t.proteinG, 'g'),
                                    _progress(tr('지'), parseInt(_fat.text), t.fatG, 'g'),
                                    if (t.memo.isNotEmpty)
                                      Text('“${t.memo}”',
                                          style: TextStyle(
                                              color: AppColors.textMuted, fontSize: 13)),
                                  ],
                                ],
                              ),
                            ),
                            SectionTitle(tr('메모')),
                            DarkCard(
                              child: TextField(
                                controller: _memo,
                                maxLines: 3,
                                maxLength: 500,
                                onChanged: (_) => _touch(),
                                decoration: InputDecoration(
                                  hintText: tr('예) 회식이 있어서 늦게 잤어요 / 생리 2일차'),
                                  border: InputBorder.none,
                                  filled: false,
                                ),
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                tr('입력한 내용은 나와 코칭 중인 코치만 볼 수 있어요.\n모두 비우고 저장하면 이 날 기록이 지워져요.'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}
