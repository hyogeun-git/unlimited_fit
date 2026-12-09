import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/metrics.dart';
import '../models/program.dart';
import '../models/workout_log.dart';
import '../screens/video_detail_screen.dart';
import '../services/log_service.dart';
import '../services/video_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import 'neon_widgets.dart';
import 'video_widgets.dart';
import '../i18n/i18n.dart';
import '../services/rest_timer.dart';
import 'demo_sheet.dart';
import '../services/units.dart';

/// 세트 한 줄 편집 상태
class _SetRow {
  _SetRow(this.setNo, {SetLog? log, required this.extra, this.rir = false})
      : done = log?.done ?? false,
        weight = TextEditingController(text: wText(log?.weight)),
        reps = TextEditingController(text: log?.reps?.toString() ?? ''),
        rpe = TextEditingController(
            text: fmtNum(rir && log?.rpe != null ? 10 - log!.rpe! : log?.rpe)),
        saved = log != null;

  /// 코치가 RPE 대신 RIR 로 처방했으면 이 칸은 RIR (저장은 RPE = 10 − RIR 로: 1RM 계산과 맞게)
  final bool rir;

  final int setNo;
  final bool extra; // 계획보다 추가한 세트
  bool done;
  bool saved; // DB에 기록이 있는지
  final TextEditingController weight;
  final TextEditingController reps;
  final TextEditingController rpe;

  bool get hasValues =>
      weight.text.trim().isNotEmpty ||
      reps.text.trim().isNotEmpty ||
      rpe.text.trim().isNotEmpty;

  SetLog toLog() => SetLog(
        setNo: setNo,
        done: done,
        weight: Units.toKg(double.tryParse(weight.text.trim())),
        reps: int.tryParse(reps.text.trim()),
        rpe: _rpeValue(),
      );

  double? _rpeValue() {
    final v = double.tryParse(rpe.text.trim());
    if (v == null) return null;
    return rir ? (10 - v).clamp(1.0, 10.0).toDouble() : v;
  }

  void dispose() {
    weight.dispose();
    reps.dispose();
    rpe.dispose();
  }
}

/// 애슬릿 > 오늘 운동: 종목 하나의 실제 기록 카드
/// 세트별 무게·횟수·RPE 입력, 완료 체크, 세트 추가, 메모·종목 변경, 영상 촬영/업로드
class ExerciseLogCard extends StatefulWidget {
  const ExerciseLogCard({
    super.key,
    required this.exercise,
    required this.programId,
    required this.initialLogs,
    required this.initialNote,
    required this.initialVideos,
    required this.onProgress,
    this.label = '',
    this.coachId = '',
  });

  /// 프로그램을 만든 코치 (시범·포인트 라이브러리 찾기용)
  final String coachId;

  final ProgramExercise exercise;

  /// 종목 번호 (슈퍼세트면 A1, A2 …)
  final String label;
  final String programId;
  final Map<int, SetLog> initialLogs;
  final ExerciseNote initialNote;
  final List<VideoItem> initialVideos;

  /// (완료 세트 수, 전체 세트 수)
  final void Function(int done, int total) onProgress;

  @override
  State<ExerciseLogCard> createState() => _ExerciseLogCardState();
}

class _ExerciseLogCardState extends State<ExerciseLogCard> {
  late final List<_SetRow> _rows;
  late ExerciseNote _note = widget.initialNote;
  late List<VideoItem> _videos = List.of(widget.initialVideos);
  final Map<int, Timer> _timers = {};
  bool _uploading = false;

  ProgramExercise get e => widget.exercise;
  int get _planned => math.max(e.plannedSets, 1);

  /// RPE 칸을 숨기고 RIR 로 처방한 종목
  bool get _rirMode => e.isOn('rir') && e.isOff('rpe');

  // 종목 결과 (코치가 켠 시간·라운드·거리·칼로리·높이)
  final Map<String, TextEditingController> _resCtrls = {};
  Timer? _resTimer;

  List<String> get _resultKeys => [for (final k in e.metricsOn) if (resultMetrics.contains(k)) k];

  TextEditingController _rc(String k) =>
      _resCtrls.putIfAbsent(k, () => TextEditingController(text: metricInputText(k, _note.results[k])));

  void _onResult(String k, String v) {
    final val = parseMetric(k, v);
    if (val == null) {
      _note.results.remove(k);
    } else {
      _note.results[k] = val;
    }
    _resTimer?.cancel();
    _resTimer = Timer(const Duration(milliseconds: 900), () async {
      try {
        await LogService.saveExerciseNote(e.id!, _note);
      } catch (err) {
        if (mounted) showMessage(context, tr('결과를 저장하지 못했어요: {0}', [err]));
      }
    });
  }

  /// 결과 칸: "결과  [라운드 7] [시간 8:32] [거리 2000m]"
  Widget _resultsBox() {
    final keys = _resultKeys;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.neon.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.neon.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('결과'), style: TextStyle(color: AppColors.neon, fontWeight: FontWeight.w800, fontSize: 13)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final k in keys)
                SizedBox(
                  width: 112,
                  child: TextField(
                    controller: _rc(k),
                    textAlign: TextAlign.center,
                    keyboardType: k == 'time_sec'
                        ? TextInputType.text
                        : const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: metricUnit(k).isEmpty ? metricName(k) : '${metricName(k)}(${metricUnit(k)})',
                      hintText: metricInputText(k, e.metric(k)),
                    ),
                    onChanged: (v) => _onResult(k, v),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final maxLogged = widget.initialLogs.keys.fold<int>(0, math.max);
    final count = math.max(_planned, maxLogged);
    _rows = [
      for (var s = 1; s <= count; s++)
        _SetRow(s, log: widget.initialLogs[s], extra: s > _planned, rir: _rirMode),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
  }

  @override
  void dispose() {
    // 입력 중이던 값은 화면을 떠날 때 저장
    for (final entry in _timers.entries) {
      if (entry.value.isActive) {
        entry.value.cancel();
        final row = _rows.where((r) => r.setNo == entry.key);
        if (row.isNotEmpty) {
          LogService.saveSet(e.id!, row.first.toLog()).catchError((_) {});
        }
      }
    }
    for (final r in _rows) {
      r.dispose();
    }
    // 적던 결과도 저장
    if (_resTimer?.isActive ?? false) {
      _resTimer!.cancel();
      LogService.saveExerciseNote(e.id!, _note).catchError((_) {});
    }
    for (final c in _resCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _report() {
    if (!mounted) return;
    widget.onProgress(_rows.where((r) => r.done).length, _rows.length);
  }

  Future<void> _save(_SetRow row) async {
    try {
      await LogService.saveSet(e.id!, row.toLog());
      row.saved = true;
    } catch (err) {
      if (mounted) showMessage(context, tr('기록을 저장하지 못했어요: {0}', [err]));
    }
  }

  /// 입력할 때마다 잠깐 기다렸다가 저장
  void _onEdit(_SetRow row) {
    _timers[row.setNo]?.cancel();
    if (!row.done && !row.hasValues && !row.saved) return;
    _timers[row.setNo] =
        Timer(const Duration(milliseconds: 800), () => _save(row));
  }

  Future<void> _toggleDone(_SetRow row) async {
    _timers[row.setNo]?.cancel();
    setState(() {
      row.done = !row.done;
      // 아무것도 안 적고 완료하면 계획대로 한 것으로 채움
      if (row.done && !row.hasValues) {
        final t = e.targetFor(row.setNo);
        row.weight.text = wText(t.weightKg);
        final plannedReps = int.tryParse(t.reps.trim());
        if (plannedReps != null) row.reps.text = '$plannedReps';
        row.rpe.text = fmtNum(_rirMode ? t.rir : t.rpe);
      }
    });
    _report();
    // 세트 완료 → 휴식 타이머 시작
    if (row.done) {
      RestTimer.onSetDone(
          e.restSec, tr('{0} {1}세트 완료', [e.name, row.setNo]));
    } else {
      RestTimer.stop();
    }
    await _save(row);
  }

  void _addSet() {
    setState(() => _rows.add(_SetRow(_rows.length + 1, extra: true, rir: _rirMode)));
    _report();
  }

  Future<void> _removeLastSet() async {
    final row = _rows.last;
    if (!row.extra) return;
    _timers.remove(row.setNo)?.cancel();
    setState(() => _rows.removeLast());
    _report();
    // 입력칸이 화면에서 사라진 뒤에 정리
    WidgetsBinding.instance.addPostFrameCallback((_) => row.dispose());
    if (row.saved) {
      try {
        await LogService.deleteSet(e.id!, row.setNo);
      } catch (err) {
        if (mounted) showMessage(context, tr('삭제하지 못했어요: {0}', [err]));
      }
    }
  }

  Future<void> _editNote() async {
    final nameC = TextEditingController(text: _note.actualName);
    final noteC = TextEditingController(text: _note.note);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('{0} 메모', [e.name])),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameC,
                decoration: InputDecoration(
                  labelText: tr('다른 종목으로 했다면 (선택)'),
                  hintText: tr('예) {0} 대신 했던 종목', [e.name]),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteC,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: tr('메모'),
                  hintText: tr('예) 3세트부터 허리가 불편해서 무게를 낮췄어요'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (!_note.isEmpty)
            TextButton(
              onPressed: () {
                nameC.clear();
                noteC.clear();
                Navigator.pop(ctx, true);
              },
              child: Text(tr('메모 삭제'),
                  style: TextStyle(color: AppColors.danger)),
            ),
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('저장'))),
        ],
      ),
    );
    final newNote = ExerciseNote(actualName: nameC.text, note: noteC.text, results: _note.results);
    nameC.dispose();
    noteC.dispose();
    if (saved != true) return;
    try {
      await LogService.saveExerciseNote(e.id!, newNote);
      if (mounted) setState(() => _note = newNote);
    } catch (err) {
      if (mounted) showMessage(context, tr('메모를 저장하지 못했어요: {0}', [err]));
    }
  }

  /// 올리기 전에: 몇 세트 영상인지 + 메모
  Future<(int?, String)?> _askVideoInfo() async {
    int? selected;
    final noteC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('{0} 영상', [e.name])),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('몇 세트 영상인가요?')),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: Text(tr('전체·선택 안 함')),
                      selected: selected == null,
                      onSelected: (_) => setLocal(() => selected = null),
                    ),
                    for (final r in _rows)
                      ChoiceChip(
                        label: Text(tr('{0}세트', [r.setNo])),
                        selected: selected == r.setNo,
                        onSelected: (_) => setLocal(() => selected = r.setNo),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: noteC,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: tr('코치에게 한마디 (선택)'),
                    hintText: tr('예) 바텀에서 허리가 말리는지 봐 주세요'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('취소'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('올리기'))),
          ],
        ),
      ),
    );
    final note = noteC.text;
    noteC.dispose();
    if (ok != true) return null;
    return (selected, note);
  }

  Future<void> _upload(PickedVideo picked) async {
    final info = await _askVideoInfo();
    if (info == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final v = await VideoService.upload(
        file: picked.file,
        programId: widget.programId,
        exerciseId: e.id,
        setNo: info.$1,
        note: info.$2,
        trimStartMs: picked.trim.startMs,
        trimEndMs: picked.trim.endMs,
      );
      if (!mounted) return;
      setState(() => _videos = [..._videos, v]);
      showMessage(context, tr('영상을 올렸어요. 코치가 바로 확인할 수 있어요.'));
    } catch (err) {
      if (mounted) showMessage(context, tr('영상을 올리지 못했어요: {0}', [err]));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _deleteVideo(VideoItem v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('영상 삭제')),
        content: Text(tr('영상 파일을 삭제할까요?\n코치가 남긴 피드백은 "삭제된 영상"과 함께 남아요.')),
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
      await VideoService.delete(v);
      if (!mounted) return;
      setState(() => _videos.removeWhere((x) => x.id == v.id));
      showMessage(context, tr('영상을 삭제했어요.'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 세트 기록 지우기 (번호를 길게 누르기)
  Future<void> _clearSet(_SetRow row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('{0}세트 기록 지우기', [row.setNo])),
        content: Text(row.extra && identical(row, _rows.last)
            ? tr('추가한 세트를 통째로 뺄까요?')
            : tr('입력한 무게·횟수·RPE와 완료 체크를 지울까요?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('지우기'))),
        ],
      ),
    );
    if (ok != true) return;
    if (row.extra && identical(row, _rows.last)) {
      await _removeLastSet();
      return;
    }
    _timers.remove(row.setNo)?.cancel();
    setState(() {
      row.done = false;
      row.weight.clear();
      row.reps.clear();
      row.rpe.clear();
    });
    _report();
    if (row.saved) {
      try {
        await LogService.deleteSet(e.id!, row.setNo);
        row.saved = false;
      } catch (err) {
        if (mounted) showMessage(context, friendlyError(err));
      }
    }
  }

  Future<void> _openVideo(VideoItem v) async {
    final deleted = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => VideoDetailScreen(video: v, isCoach: false),
    ));
    if (!mounted) return;
    if (deleted == true) {
      setState(() => _videos.removeWhere((x) => x.id == v.id));
    } else {
      setState(() => v.newFeedbackCount = 0); // 피드백 확인함
    }
  }

  // ───────── 화면 ─────────

  Widget _numField(_SetRow row, TextEditingController c, String hint,
      double width,
      {bool decimal = true}) {
    return SizedBox(
      width: width,
      child: TextField(
        controller: c,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        inputFormatters: [
          FilteringTextInputFormatter.allow(
              RegExp(decimal ? r'[0-9.]' : r'[0-9]')),
        ],
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.textMuted),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        ),
        onChanged: (_) => _onEdit(row),
      ),
    );
  }

  Widget _setRow(_SetRow row) {
    final t = e.targetFor(row.setNo);
    final plannedReps = int.tryParse(t.reps.trim());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Tooltip(
            message: tr('길게 눌러 기록 지우기'),
            child: InkWell(
              onLongPress: () => _clearSet(row),
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 34,
                height: 40,
                child: Center(
                  child: Text(
                    '${row.setNo}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: row.extra ? AppColors.neonSoft : AppColors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
          _numField(row, row.weight, wText(t.weightKg), 76),
          const SizedBox(width: 6),
          _numField(row, row.reps,
              plannedReps != null ? '$plannedReps' : t.reps, 56,
              decimal: false),
          const SizedBox(width: 6),
          _numField(row, row.rpe, fmtNum(_rirMode ? t.rir : t.rpe), 52),
          const Spacer(),
          IconButton(
            tooltip: row.done ? tr('완료 취소') : tr('완료'),
            onPressed: () => _toggleDone(row),
            icon: Icon(
              row.done
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: row.done ? AppColors.neon : AppColors.textMuted,
              size: 30,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final changed = _note.actualName.trim().isNotEmpty;
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 종목 이름 (바꿔서 했으면 표시) · 슈퍼세트면 A1/A2 표시
          Row(
            children: [
              if (widget.label.isNotEmpty && int.tryParse(widget.label) == null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.neon,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(widget.label,
                      style: TextStyle(
                          color: AppColors.onNeon, fontWeight: FontWeight.w900, fontSize: 13)),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  e.name,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    decoration: changed ? TextDecoration.lineThrough : null,
                    color: changed ? AppColors.textMuted : AppColors.white,
                  ),
                ),
              ),
              DemoButton(coachId: widget.coachId, exerciseName: e.name),
            ],
          ),
          if (widget.label.length > 1 && int.tryParse(widget.label) == null)
            Padding(
              padding: EdgeInsets.only(top: 2),
              child: Text(tr('슈퍼세트: 같은 글자 종목을 번갈아 하세요'),
                  style: TextStyle(color: AppColors.neonSoft, fontSize: 12)),
            ),
          if (changed)
            Text(tr('→ {0} (으)로 변경', [_note.actualName]),
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.neon)),
          if (e.summary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(tr('계획: {0}', [e.summary]),
                  style: TextStyle(color: AppColors.neonSoft)),
            ),
          if (e.perSet)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                [
                  for (var i = 0; i < e.setPlan.length; i++)
                    tr('{0}세트 {1}', [i + 1, e.setPlan[i].summary])
                ].join('\n'),
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
            ),
          if (e.memo.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(tr('코치: {0}', [e.memo]),
                  style: TextStyle(color: AppColors.textMuted)),
            ),
          const SizedBox(height: 10),

          // 표 머리
          Row(
            children: [
              SizedBox(
                  width: 34,
                  child: Text(tr('세트'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12, color: AppColors.textMuted))),
              SizedBox(
                  width: 76,
                  child: Text(Units.w,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12, color: AppColors.textMuted))),
              SizedBox(width: 6),
              SizedBox(
                  width: 56,
                  child: Text(tr('횟수'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12, color: AppColors.textMuted))),
              SizedBox(width: 6),
              SizedBox(
                  width: 52,
                  child: Text(_rirMode ? 'RIR' : 'RPE',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12, color: AppColors.textMuted))),
            ],
          ),
          for (final r in _rows) _setRow(r),

          // 종목 결과 (AMRAP 라운드·For Time 기록·거리·칼로리·높이)
          if (_resultKeys.isNotEmpty) _resultsBox(),
          // 세트 추가/삭제, 메모
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: _addSet,
                icon: const Icon(Icons.add, size: 18),
                label: Text(tr('세트 추가')),
              ),
              if (_rows.isNotEmpty && _rows.last.extra)
                TextButton.icon(
                  onPressed: _removeLastSet,
                  icon: const Icon(Icons.remove, size: 18),
                  label: Text(tr('마지막 세트 빼기')),
                ),
              TextButton.icon(
                onPressed: _editNote,
                icon: const Icon(Icons.edit_note_rounded, size: 20),
                label: Text(_note.isEmpty ? tr('메모·종목 변경') : tr('메모 수정')),
              ),
            ],
          ),
          if (_note.note.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 4),
              child: Text('📝 ${_note.note}',
                  style: TextStyle(color: AppColors.white)),
            ),

          const Divider(height: 20),
          // 영상
          Row(
            children: [
              Icon(Icons.videocam_rounded,
                  size: 18, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Text(tr('운동 영상 {0}', [_videos.length]),
                  style: TextStyle(color: AppColors.textMuted)),
            ],
          ),
          const SizedBox(height: 6),
          if (_videos.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < _videos.length; i++)
                  InputChip(
                    avatar: Icon(
                        _videos[i].isDeleted
                            ? Icons.videocam_off_rounded
                            : Icons.play_circle_fill_rounded,
                        color: AppColors.neon),
                    deleteIcon: const Icon(Icons.close, size: 16),
                    deleteButtonTooltipMessage: tr('영상 삭제'),
                    onDeleted: _videos[i].isDeleted
                        ? null
                        : () => _deleteVideo(_videos[i]),
                    label: Text(
                      tr('{0}{1} · {2}{3}{4}', [_videos[i].isDeleted ? tr('(삭제됨) ') : '', _videos[i].setNo != null ? tr('{0}세트', [_videos[i].setNo]) : tr('영상 {0}', [i + 1]), fmtDateTime(_videos[i].createdAt), _videos[i].feedbackCount > 0 ? tr(' · 피드백 {0}', [_videos[i].feedbackCount]) : '', _videos[i].newFeedbackCount > 0 ? ' NEW' : '']),
                    ),
                    onPressed: () => _openVideo(_videos[i]),
                  ),
              ],
            ),
          const SizedBox(height: 8),
          VideoPickButtons(busy: _uploading, onPicked: _upload),
        ],
      ),
    );
  }
}

/// 그날 운동 메모 카드
class DayNoteCard extends StatefulWidget {
  const DayNoteCard({super.key, required this.dayId, required this.initial});

  final String dayId;
  final DayNote initial;

  @override
  State<DayNoteCard> createState() => _DayNoteCardState();
}

class _DayNoteCardState extends State<DayNoteCard> {
  late final _note = TextEditingController(text: widget.initial.note);
  late final _rpe =
      TextEditingController(text: fmtNum(widget.initial.sessionRpe));
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    _rpe.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await LogService.saveDayNote(
        widget.dayId,
        DayNote(
            note: _note.text, sessionRpe: double.tryParse(_rpe.text.trim())),
      );
      if (mounted) showMessage(context, tr('오늘 운동 메모를 저장했어요.'));
    } catch (e) {
      if (mounted) showMessage(context, tr('저장하지 못했어요: {0}', [e]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('오늘 운동 메모'),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: tr('컨디션, 수면, 통증, 느낀 점 등을 코치에게 남겨 주세요.'),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(tr('오늘 전체 강도 (RPE 1~10)')),
              const SizedBox(width: 12),
              SizedBox(
                width: 64,
                child: TextField(
                  controller: _rpe,
                  textAlign: TextAlign.center,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: _saving
                    ? null
                    : () {
                        _note.clear();
                        _rpe.clear();
                        _save();
                      },
                child: Text(tr('지우기'),
                    style: TextStyle(color: AppColors.textMuted)),
              ),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? tr('저장 중…') : tr('저장')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
