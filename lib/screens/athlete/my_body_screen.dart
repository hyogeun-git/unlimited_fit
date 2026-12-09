import 'package:flutter/material.dart';

import '../../models/body.dart';
import '../../models/program.dart';
import '../../services/body_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/line_chart.dart';
import '../../widgets/neon_widgets.dart';
import '../../widgets/num_field.dart';
import '../../i18n/i18n.dart';
import '../../services/units.dart';
import '../../widgets/motion.dart';

/// 애슬릿 > 내 신체 정보 · 운동 기록(1RM)
class MyBodyScreen extends StatefulWidget {
  const MyBodyScreen({super.key});

  @override
  State<MyBodyScreen> createState() => _MyBodyScreenState();
}

class _MyBodyScreenState extends State<MyBodyScreen> {
  bool _loading = true;
  bool _saving = false;
  Object? _error;
  List<PerfRecord> _perf = [];
  List<DailyCheckin> _checkins = []; // 최근 90일 (최신 순)

  final _height = TextEditingController();
  final _weight = TextEditingController();
  final _years = TextEditingController();
  final _months = TextEditingController();
  final _goal = TextEditingController();
  String? _sex;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_height, _weight, _years, _months, _goal]) {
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
      final b = await BodyService.body();
      final perf = await BodyService.perf();
      final checkins = await BodyService.recentCheckins(days: 90);
      if (!mounted) return;
      _height.text = numText(b.heightCm);
      _weight.text = numText(Units.dispBody(b.weightKg));
      final m = b.experienceMonths;
      _years.text = m == null ? '' : '${m ~/ 12}';
      _months.text = m == null ? '' : '${m % 12}';
      _goal.text = b.goal;
      setState(() {
        _sex = b.sex;
        _perf = perf;
        _checkins = checkins;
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

  Future<void> _reloadPerf() async {
    try {
      final perf = await BodyService.perf();
      if (mounted) setState(() => _perf = perf);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _saveBody() async {
    final y = parseInt(_years.text), mo = parseInt(_months.text);
    final b = AthleteBody(
      heightCm: parseDouble(_height.text),
      weightKg: Units.toKg(parseDouble(_weight.text)),
      sex: _sex,
      experienceMonths: (y == null && mo == null) ? null : (y ?? 0) * 12 + (mo ?? 0),
      goal: _goal.text,
    );
    if (b.heightCm != null && (b.heightCm! < 50 || b.heightCm! > 260)) {
      showMessage(context, tr('키를 확인해 주세요.'));
      return;
    }
    if (b.weightKg != null && (b.weightKg! < 20 || b.weightKg! > 400)) {
      showMessage(context, tr('체중을 확인해 주세요.'));
      return;
    }
    setState(() => _saving = true);
    try {
      await BodyService.saveBody(b);
      if (mounted) showMessage(context, tr('신체 정보를 저장했어요.'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 실제 1RM 추가 / 고치기 (실제로 1회 든 무게만)
  Future<void> _addPerf({LiftType? preset, String? customName, PerfRecord? edit}) async {
    String key = edit?.liftKey ?? preset?.key ?? (customName != null ? 'custom' : liftTypes.first.key);
    final nameC = TextEditingController(text: edit?.liftName ?? customName ?? '');
    final weightC = TextEditingController(text: edit == null ? '' : wText(edit.valueKg));
    var date = edit?.recordedOn ?? DateTime.now();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final type = liftTypeOf(key);
        return AlertDialog(
          title: Text(edit == null ? tr('실제 1RM 기록 추가') : tr('실제 1RM 기록 고치기')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: key,
                    decoration: InputDecoration(labelText: tr('종목')),
                    items: [
                      for (final t in liftTypes)
                        DropdownMenuItem(value: t.key, child: Text(t.name)),
                      DropdownMenuItem(value: 'custom', child: Text(tr('직접 입력'))),
                    ],
                    onChanged: edit != null ? null : (v) => setLocal(() => key = v ?? key),
                  ),
                  if (key == 'custom')
                    TextField(
                      controller: nameC,
                      enabled: edit == null,
                      maxLength: 40,
                      decoration: InputDecoration(
                          labelText: tr('종목 이름'), hintText: tr('예) 힙 쓰러스트')),
                    ),
                  const SizedBox(height: 8),
                  NumField(
                    controller: weightC,
                    label: type?.added == true ? tr('1회 성공한 추가 무게') : tr('1회 성공한 무게'),
                    suffix: Units.w,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    type?.added == true
                        ? tr('몸무게 외에 더한 무게를 적어 주세요. (예: 벨트에 20kg → 20)')
                        : tr('실제로 1회 성공한 무게만 적어 주세요.'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                  Text(
                    tr('예상 1RM은 운동 기록(2~12회, RPE)으로 자동 계산돼요. 직접 적지 않아도 돼요.'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (d != null) setLocal(() => date = d);
                    },
                    icon: const Icon(Icons.event_rounded),
                    label: Text(tr('기록한 날 {0}', [fmtDate(date)])),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
            FilledButton(
              onPressed: () async {
                final name = key == 'custom' ? nameC.text.trim() : liftTypeOf(key)!.koName;
                final w = Units.toKg(parseDouble(weightC.text));
                if (name.isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text(tr('종목 이름을 적어 주세요.'))));
                  return;
                }
                if (w == null || w < 0 || w > 1000) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text(tr('무게를 확인해 주세요.'))));
                  return;
                }
                final kg = (w * 10).round() / 10;
                try {
                  if (edit == null) {
                    await BodyService.addPerf(
                        liftKey: key, liftName: name, valueKg: kg, recordedOn: date);
                  } else {
                    await BodyService.updatePerf(edit.id, valueKg: kg, recordedOn: date);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(SnackBar(content: Text(friendlyError(e))));
                  }
                }
              },
              child: Text(edit == null ? tr('추가') : tr('저장')),
            ),
          ],
        );
      }),
    );
    nameC.dispose();
    weightC.dispose();
    if (saved == true) _reloadPerf();
  }

  /// 종목 기록 이력: 실제 1RM(고치기·삭제) + 예상 1RM(자동, 보기만)
  Future<void> _showHistory(PerfRecord latest) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final all = _perf.where((r) => r.groupKey == latest.groupKey).toList();
        final actual = all.where((r) => !r.isEstimated).toList().reversed.toList();
        final est = all.where((r) => r.isEstimated).toList().reversed.toList();
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(tr('{0} 기록', [trData(latest.liftName)]),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ),
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        final t = liftTypeOf(latest.liftKey);
                        _addPerf(preset: t, customName: t == null ? latest.liftName : null);
                      },
                      icon: const Icon(Icons.add),
                      label: Text(tr('실제 1RM 추가')),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(tr('실제 1RM'), style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(tr('실제로 1회 든 무게예요. 운동 기록에서 1회를 성공해도 자동으로 올라가요.'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                const SizedBox(height: 8),
                if (actual.isEmpty)
                  Text(tr('아직 실제 1RM 기록이 없어요.'),
                      style: TextStyle(color: AppColors.textMuted))
                else ...[
                  SimpleLineChart(points: [
                    for (final r in actual.reversed) ChartPoint(r.recordedOn, r.valueKg)
                  ]),
                  for (final r in actual)
                    FadeIn(child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(r.valueLabel,
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text(tr('{0}. {1}{2}', [r.recordedOn.year, fmtDate(r.recordedOn), r.source == 'auto' ? tr(' · 운동 기록에서 자동') : ''])),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: tr('고치기'),
                            icon: Icon(Icons.edit_outlined, color: AppColors.textSub),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _addPerf(edit: r);
                            },
                          ),
                          IconButton(
                            tooltip: tr('삭제'),
                            icon: Icon(Icons.delete_outline, color: AppColors.danger),
                            onPressed: () async {
                              try {
                                await BodyService.deletePerf(r.id);
                                _perf.removeWhere((x) => x.id == r.id);
                                if (mounted) setState(() {});
                                setLocal(() {});
                                if (all.length <= 1 && ctx.mounted) Navigator.pop(ctx);
                              } catch (e) {
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx)
                                      .showSnackBar(SnackBar(content: Text(friendlyError(e))));
                                }
                              }
                            },
                          ),
                        ],
                      ),
                    )),
                ],
                if (est.isNotEmpty) ...[
                  const Divider(height: 28),
                  Text(tr('예상 1RM (자동)'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(tr('운동 기록(2~12회, RPE)으로 계산한 값이에요. 직접 고치거나 지울 수 없어요.'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                  const SizedBox(height: 8),
                  SimpleLineChart(points: [
                    for (final r in est.reversed) ChartPoint(r.recordedOn, r.valueKg)
                  ]),
                  for (final r in est)
                    FadeIn(child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.auto_graph_rounded, color: AppColors.textMuted, size: 20),
                      title: Text(r.valueLabel,
                          style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textSub)),
                      subtitle: Text(tr('{0}. {1}', [r.recordedOn.year, fmtDate(r.recordedOn)])),
                    )),
                ],
              ],
            ),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final latest = latestPerf(_perf);
    return Scaffold(
      appBar: AppBar(title: Text(tr('내 신체 정보 · 운동 기록'))),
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
                          Text(
                            tr('입력한 정보는 나와 코칭 중인 코치만 볼 수 있어요.'),
                            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                          ),
                          SectionTitle(tr('신체 정보')),
                          DarkCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Text(tr('성별'),
                                        style: TextStyle(fontWeight: FontWeight.w700)),
                                    const SizedBox(width: 12),
                                    for (final s in [('M', tr('남')), ('F', tr('여'))]) ...[
                                      ChoiceChip(
                                        label: Text(s.$2),
                                        selected: _sex == s.$1,
                                        showCheckmark: false,
                                        onSelected: (sel) =>
                                            setState(() => _sex = sel ? s.$1 : null),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                        child: NumField(
                                            controller: _height, label: tr('키'), suffix: 'cm')),
                                    const SizedBox(width: 12),
                                    Expanded(
                                        child: NumField(
                                            controller: _weight, label: tr('체중'), suffix: Units.w)),
                                  ],
                                ),
                                Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: Text(tr('체중은 데일리 체크인에 공복 체중을 적으면 자동으로 바뀌어요.'),
                                      style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Text(tr('운동 경력'),
                                        style: TextStyle(fontWeight: FontWeight.w700)),
                                    const SizedBox(width: 12),
                                    SizedBox(
                                        width: 80,
                                        child: NumField(
                                            controller: _years,
                                            label: tr('년'),
                                            suffix: tr('년'),
                                            decimal: false)),
                                    const SizedBox(width: 10),
                                    SizedBox(
                                        width: 80,
                                        child: NumField(
                                            controller: _months,
                                            label: tr('개월'),
                                            suffix: tr('개월'),
                                            decimal: false)),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _goal,
                                  maxLength: 200,
                                  decoration: InputDecoration(
                                    labelText: tr('운동 목표'),
                                    hintText: tr('예) 3월 파워리프팅 대회 / 체지방 줄이기'),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton(
                                    onPressed: _saving ? null : _saveBody,
                                    child: Text(_saving ? tr('저장 중…') : tr('신체 정보 저장')),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SectionTitle(tr('공복 체중 변화 (90일)')),
                          DarkCard(
                            child: SimpleLineChart(
                              points: [
                                for (final c in _checkins.reversed)
                                  if (c.weightKg != null) ChartPoint(c.day, c.weightKg!)
                              ],
                              emptyText: tr('데일리 체크인에 공복 체중을 2번 이상 적으면 그래프가 보여요.'),
                            ),
                          ),
                          SectionTitle(
                            tr('운동 퍼포먼스 (1RM)'),
                            trailing: TextButton.icon(
                              onPressed: () => _addPerf(),
                              icon: const Icon(Icons.add),
                              label: Text(tr('실제 1RM 추가')),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.fromLTRB(4, 0, 4, 6),
                            child: Text(
                              tr('1RM은 실제로 1회 든 무게만 기록해요. 직접 적거나, 운동 기록에서 1회를 성공하면 자동으로 올라가요.\n예상 1RM은 운동 기록(2~12회, RPE)으로 자동 계산되고 직접 고칠 수 없어요.\n(3대 운동·OHP·중량 풀업·딥스, 그리고 여기 직접 추가한 종목 이름과 같은 운동)'),
                              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                            ),
                          ),
                          if (latest.isEmpty)
                            DarkCard(
                              onTap: () => _addPerf(),
                              child: Text(
                                tr('3대 운동, 중량 풀업·딥스 같은 기록을 넣어 주세요.\n코치가 무게를 정할 때 기준으로 써요.'),
                                style: TextStyle(color: AppColors.textMuted),
                              ),
                            ),
                          for (final r in latest)
                            Builder(builder: (context) {
                              // r: 실제 1RM (없으면 예상 1RM)
                              final est = latestEstimatedOf(_perf, r.groupKey);
                              return DarkCard(
                                onTap: () => _showHistory(r),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(r.liftName,
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w700, fontSize: 16)),
                                          Text(
                                            r.isEstimated
                                                ? tr('실제 1RM 기록 없음')
                                                : tr('{0} · 기록 {1}개', [fmtDate(r.recordedOn), _perf.where((x) => x.groupKey == r.groupKey && !x.isEstimated).length]),
                                            style: TextStyle(
                                                color: AppColors.textMuted, fontSize: 13),
                                          ),
                                          if (est != null)
                                            Text(tr('예상 1RM {0}', [est.valueLabel]),
                                                style: TextStyle(
                                                    color: AppColors.textSub, fontSize: 13)),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text('1RM',
                                            style: TextStyle(
                                                color: AppColors.textMuted, fontSize: 11)),
                                        Text(r.isEstimated ? '-' : r.valueLabel,
                                            style: TextStyle(
                                                fontSize: 20,
                                                fontWeight: FontWeight.w900,
                                                color: AppColors.neon)),
                                      ],
                                    ),
                                    Icon(Icons.chevron_right, color: AppColors.textMuted),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }
}
