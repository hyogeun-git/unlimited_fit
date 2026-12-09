import 'dart:async';

import 'package:flutter/material.dart';

import '../models/workout_log.dart';
import '../services/log_service.dart';
import '../services/video_service.dart';
import '../theme/app_colors.dart';
import '../widgets/common.dart';
import '../widgets/neon_widgets.dart';
import '../widgets/video_widgets.dart';
import '../i18n/i18n.dart';
import 'video_player_screen.dart';
import '../widgets/motion.dart';
import '../models/analysis_labels.dart';
import '../models/vbt.dart';
import '../models/video_analysis.dart';
import '../services/analysis_service.dart';
import '../widgets/analysis_overlay.dart';
import '../widgets/set_hud.dart';
import 'analysis_setup_screen.dart';
import '../config/app_config.dart';

/// 운동 영상 상세: 원본 영상 + 코치 피드백 목록
/// 코치는 여기서 글·영상 피드백을 남김
class VideoDetailScreen extends StatefulWidget {
  const VideoDetailScreen({
    super.key,
    required this.video,
    required this.isCoach,
    this.embedded = false,
    this.onChanged,
    this.onClosed,
  });

  final VideoItem video;
  final bool isCoach;

  /// PC 화면에서 목록 옆에 붙여 보여줄 때 (뒤로 가기 없음)
  final bool embedded;

  /// 삭제·피드백 등으로 목록을 새로 불러와야 할 때
  final VoidCallback? onChanged;

  /// PC 화면에서 이 영상을 지워 닫아야 할 때
  final VoidCallback? onClosed;

  @override
  State<VideoDetailScreen> createState() => _VideoDetailScreenState();
}

class _VideoDetailScreenState extends State<VideoDetailScreen> {
  List<VideoItem>? _feedback;
  Map<int, SetLog> _setLogs = {}; // 이 종목의 실제 기록
  Object? _error;
  bool _sending = false;
  final _noteController = TextEditingController();

  // 영상 분석 (스켈레톤 + 바 경로·속도)
  VideoAnalysis? _analysis;
  AnalysisData? _analysisData;
  Timer? _analysisPoll;
  VbtReport? _vbt;

  VideoItem get v => widget.video;

  /// 영상 속 세트 카드: 프로그램 목표 + 실제 기록
  SetHudInfo? get _hud {
    final plan = v.plan;
    if (plan == null && v.exerciseName.isEmpty) return null;
    final no = v.setNo;
    final tgt = plan == null ? null : (no != null ? plan.targetFor(no) : plan.targetFor(1));
    final pct = plan == null
        ? null
        : (plan.perSet && no != null && no >= 1 && no <= plan.setPlan.length
            ? plan.setPlan[no - 1].percent1rm
            : plan.percent1rm);
    final log = no == null ? null : _setLogs[no];
    return SetHudInfo(
      exercise: v.exerciseName,
      setNo: no,
      plannedSets: plan?.plannedSets,
      targetReps: tgt?.reps ?? '',
      targetKg: tgt?.weightKg,
      targetPct: tgt?.weightKg == null ? pct : null,
      targetRpe: tgt?.rpe,
      actualKg: log?.weight,
      actualReps: log?.reps,
      actualRpe: log?.rpe,
    );
  }

  Future<void> _loadAnalysis() async {
    // 정리된 영상도 분석 요약(렙 속도·VBT)은 보여 줌
    if (v.storagePath == null) return;
    try {
      final a = await AnalysisService.of(v.id);
      AnalysisData? d;
      VbtReport? vbt;
      if (a != null && a.isDone) {
        if (v.hasVideo && a.dataPath != null) d = await AnalysisService.data(a);
        // VBT: 종목을 고른 분석만 (같은 종목끼리 비교)
        if (a.exercise != null) {
          try {
            final pts = await AnalysisService.points(v.id);
            vbt = Vbt.build(points: pts, exercise: a.exercise, reps: a.reps);
          } catch (_) {
            // SQL v28 실행 전: VBT 칸만 숨김
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _analysis = a;
        _analysisData = d;
        _vbt = vbt;
      });
      // 분석 중이면 8초마다 확인
      _analysisPoll?.cancel();
      if (a != null && a.isWaiting) {
        _analysisPoll = Timer(const Duration(seconds: 8), _loadAnalysis);
      }
    } catch (_) {
      // SQL v26 실행 전이거나 네트워크 문제: 분석 칸만 조용히 숨김
    }
  }

  Future<void> _startAnalysis() async {
    final path = v.storagePath;
    if (path == null) return;
    try {
      final url = await VideoService.playUrl(path);
      if (!mounted) return;
      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => AnalysisSetupScreen(
          videoId: v.id,
          url: url,
          startMs: v.trimStartMs,
          exerciseName: v.exerciseName,
          initialExercise: _analysis?.exercise,
          initialCamera: _analysis?.camera,
          athleteId: v.athleteId,
        ),
      ));
      if (ok == true) {
        if (mounted) showMessage(context, tr('분석을 요청했어요. 끝나면 알림으로 알려 드려요.'));
        _loadAnalysis();
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 영상 분석 카드: 요청 / 진행 상태 / 렙별 속도
  Widget _analysisCard() {
    final a = _analysis;
    final title = Row(
      children: [
        Icon(Icons.query_stats_rounded, color: AppColors.neon, size: 20),
        const SizedBox(width: 8),
        Expanded(
            child: Text(tr('영상 분석 · 관절 · 바 경로·속도'),
                style: const TextStyle(fontWeight: FontWeight.w800))),
        if (a != null && !a.isWaiting && v.hasVideo)
          TextButton(onPressed: _startAnalysis, child: Text(tr('다시 분석'))),
      ],
    );
    final body = <Widget>[];
    if (a == null) {
      body.addAll([
        Text(tr('영상 위에 관절 스켈레톤과 바벨 경로를 그리고, 렙마다 바 속도를 계산해요.'),
            style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _startAnalysis,
          icon: const Icon(Icons.auto_graph_rounded),
          label: Text(tr('분석하기')),
        ),
      ]);
    } else if (a.isWaiting) {
      body.add(Row(children: [
        const InfinityLoader(size: 28),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
              a.status == 'queued'
                  ? tr('분석 대기 중… (분석 PC가 켜져 있어야 해요)')
                  : tr('분석 중… 보통 1~2분 걸려요'),
              style: TextStyle(color: AppColors.textSub)),
        ),
      ]));
    } else if (a.isFailed) {
      body.add(Text(tr('분석하지 못했어요: {0}', [a.error ?? '']),
          style: TextStyle(color: AppColors.danger, fontSize: 13)));
    } else {
      final best = a.bestMcv, loss = a.lossPct, dev = a.maxDevCm;
      body.addAll([
        Wrap(spacing: 8, runSpacing: 6, children: [
          if (a.exercise != null) _statChip(exerciseLabel(a.exercise)),
          _statChip(tr('렙 {0}개', [a.reps.length])),
          if (a.isRel)
            _statChip(tr('상대 속도 (렙끼리 비교)'))
          else if (best != null)
            _statChip(tr('최고 평균 속도 {0} m/s', [best.toStringAsFixed(2)])),
          if (a.scale == 'height') _statChip(tr('키 기준 자')),
          if (_analysisData?.track == 'joint')
            _statChip(tr('추적: {0}', [jointName(_analysisData!.joint)]))
          else if (_analysisData?.track == 'point')
            _statChip(tr('추적: 찍은 지점')),
          if (a.track == 'auto') _statChip(tr('자동 선택')),
          if (loss != null) _statChip(tr('속도 감소 {0}%', [loss.toStringAsFixed(0)])),
          if (dev != null && !a.isRel) _statChip(tr('최대 흔들림 {0}cm', [dev.toStringAsFixed(1)])),
          if (a.consistency != null) _statChip(tr('렙 일관성 {0}점', [a.consistency])),
        ]),
        if (a.breakdown != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.4)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.warning_amber_rounded, color: AppColors.warn, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('동작이 가장 크게 무너진 곳'),
                      style: TextStyle(color: AppColors.warn, fontWeight: FontWeight.w800, fontSize: 13)),
                  const SizedBox(height: 2),
                  Text(breakdownText(a.breakdown!, camera: a.camera), style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 2),
                  Text(tr('영상의 그 순간에 빨간 원으로 표시돼요.'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 11)),
                ]),
              ),
            ]),
          ),
        ] else if (a.consistency != null) ...[
          const SizedBox(height: 8),
          Text(tr('✓ 렙마다 동작이 고르게 유지됐어요. (크게 무너진 렙 없음)'),
              style: TextStyle(color: AppColors.neon, fontSize: 12)),
        ],
        if (a.reps.isNotEmpty) ...[
          const SizedBox(height: 10),
          RepTable(reps: a.reps, breakdownRep: a.breakdown?.n),
          if (a.reps.any((r) => r.worst != null))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(tr('평균과 차이: 그 렙에서 다른 렙들의 평균 동작과 가장 크게 달랐던 값이에요.'),
                  style: TextStyle(color: AppColors.textMuted, fontSize: 11)),
            ),
        ],
        if (_vbt != null) ...[
          const SizedBox(height: 12),
          _vbtSection(_vbt!),
        ],
        for (final w in a.warnings)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('⚠ ${trServer(w)}', style: TextStyle(color: AppColors.warn, fontSize: 12)),
          ),
        const SizedBox(height: 6),
        Text(
            v.hasVideo
                ? tr('영상을 재생하면 관절·바 경로가 겹쳐 보여요. 아래 버튼으로 켜고 끌 수 있어요.')
                : tr('영상 파일은 정리돼서 겹쳐 보기는 할 수 없지만, 렙 속도 기록은 남아 있어요.'),
            style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
      ]);
    }
    return DarkCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, const SizedBox(height: 8), ...body]),
    );
  }

  /// 속도 기반 훈련: 추정 1RM · 컨디션 · 남은 렙 · 세트 종료 기준
  Widget _vbtSection(VbtReport r) {
    Widget row(IconData icon, String title, String value, {String? sub, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: color ?? AppColors.neon),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                    Text(value, style: TextStyle(fontWeight: FontWeight.w800, color: color)),
                    if (sub != null)
                      Text(sub, style: TextStyle(color: AppColors.textMuted, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
        );
    final e1 = r.e1rm;
    final rd = r.readinessPct;
    final loss = r.lossPct;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.neon.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.neon.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('속도 기반 분석 (VBT)'), style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          if (r.rel)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(tr('상대 속도 분석이라 m/s 계산(추정 1RM·컨디션·남은 렙)은 하지 않아요. 속도 감소와 렙 일관성은 볼 수 있어요.'),
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
            )
          else if (!r.e1rmSupported)
            row(Icons.emoji_events_outlined, tr('추정 1RM'), tr('이 종목은 1RM을 추정하지 않아요'),
                sub: tr('바벨 3대 운동만 지원해요. (풀업·딥스는 몸무게가 섞이고, 덤벨은 기준 속도가 아직 없어요)'))
          else
          row(
            Icons.emoji_events_outlined,
            r.e1rmToday ? tr('오늘의 추정 1RM') : tr('추정 1RM (최근 기록)'),
            e1 == null ? tr('아직 계산할 수 없어요') : tr('약 {0}kg', [_kg(e1)]),
            sub: e1 == null
                ? tr('무게가 다른 세트를 2개 이상 분석하면 계산돼요. (세트 무게가 기록돼 있어야 해요)')
                : tr('세트 {0}개의 무게-속도 기준 · 1RM 속도 {1} m/s로 계산', [r.e1rmSets, (r.mvt ?? 0).toStringAsFixed(2)]),
          ),
          if (rd != null)
            row(
              Icons.bolt_rounded,
              tr('오늘 컨디션 ({0}kg 기준)', [_kg(r.weight ?? 0)]),
              rd >= 5
                  ? tr('평소보다 {0}% 빠름 · 컨디션 좋음', [rd.abs().toStringAsFixed(0)])
                  : rd <= -5
                      ? tr('평소보다 {0}% 느림', [rd.abs().toStringAsFixed(0)])
                      : tr('평소와 비슷 ({0}%)', [rd.toStringAsFixed(0)]),
              sub: rd <= -5 ? tr('오늘은 탑세트 무게를 2.5~5% 낮추는 걸 고려해 보세요.') : null,
              color: rd <= -5 ? AppColors.warn : null,
            ),
          if (!r.rel)
            row(
              Icons.battery_charging_full_rounded,
              tr('남은 렙 (실패까지, 추정)'),
              r.mvt == null
                  ? tr('이 종목은 기준 속도가 없어 계산하지 않아요')
                  : r.nearLimit
                      ? tr('거의 한계예요 (0~1렙)')
                      : r.rir == null
                          ? tr('렙 3개 이상, 속도가 줄어드는 세트에서 계산돼요')
                          : tr('약 {0}렙', [r.rir]),
              color: r.nearLimit ? AppColors.warn : null,
            ),
          if (loss != null)
            row(
              Icons.trending_down_rounded,
              tr('속도 감소 (세트 종료 기준 {0}%)', [VbtReport.lossLimit.round()]),
              r.stopReached
                  ? tr('{0}% · 기준 도달, 세트 종료 권장', [loss.toStringAsFixed(0)])
                  : tr('{0}% · 아직 여유 있어요', [loss.toStringAsFixed(0)]),
              color: r.stopReached ? AppColors.warn : null,
            ),
          const SizedBox(height: 4),
          Text(tr('모두 추정값이에요. 같은 종목을 꾸준히 분석할수록 정확해져요.'),
              style: TextStyle(color: AppColors.textMuted, fontSize: 11)),
        ],
      ),
    );
  }

  static String _kg(double kg) {
    final r = (kg * 2).round() / 2; // 0.5kg 단위
    return r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(1);
  }

  /// 정리 2주 전부터: "영상은 12/31에 정리돼요 (D-12)"
  String? _expiryNote() {
    final on = v.expiresOn;
    if (on == null || v.isDeleted) return null;
    final left = on.difference(DateTime.now()).inDays;
    if (left > 14) return null;
    return tr('⌛ 이 영상 파일은 {0}에 정리돼요 (D-{1}). 기록·피드백·속도 분석 결과는 남아요.',
        ['${on.month}/${on.day}', left < 0 ? 0 : left]);
  }

  Widget _statChip(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.neon.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(t, style: TextStyle(color: AppColors.neon, fontSize: 12, fontWeight: FontWeight.w700)),
      );

  @override
  void initState() {
    super.initState();
    _load();
    _loadAnalysis();
    if (widget.isCoach && v.coachSeenAt == null) {
      VideoService.markSeen(v.id).then((_) => widget.onChanged?.call()).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _analysisPoll?.cancel();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await VideoService.feedbackOf(v.id);
      final exId = v.exerciseId;
      final logs = exId == null
          ? <String, Map<int, SetLog>>{}
          : await LogService.setLogs([exId]);
      if (mounted) {
        setState(() {
          _feedback = list;
          _setLogs = logs[exId] ?? {};
        });
      }
      // 애슬릿이 열어 보면 피드백 확인 표시
      if (!widget.isCoach && list.any((f) => f.athleteSeenAt == null)) {
        VideoService.markFeedbackSeen(v.id).catchError((_) {});
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// 피드백 보내기 (글만, 또는 글+영상)
  Future<void> _send({PickedVideo? picked}) async {
    final file = picked?.file;
    final note = _noteController.text.trim();
    if (file == null && note.isEmpty) {
      showMessage(context, tr('피드백 내용을 입력하거나 영상을 올려 주세요.'));
      return;
    }
    setState(() => _sending = true);
    try {
      await VideoService.upload(
        file: file,
        programId: v.programId,
        exerciseId: v.exerciseId,
        kind: 'feedback',
        parentId: v.id,
        note: note,
        trimStartMs: picked?.trim.startMs,
        trimEndMs: picked?.trim.endMs,
      );
      _noteController.clear();
      if (!mounted) return;
      showMessage(context, tr('피드백을 보냈어요.'));
      _load();
    } catch (e) {
      if (mounted) showMessage(context, tr('보내지 못했어요: {0}', [friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(VideoItem item) async {
    final r = await showVideoDeleteMenu(context, item);
    if (!mounted || r == null) return;
    // 원본 영상을 지웠거나 내 화면에서 숨겼으면 화면 닫기
    if (item.id == v.id && (r == 'hide' || !item.isFeedback)) {
      if (widget.embedded) {
        widget.onClosed?.call();
      } else {
        Navigator.of(context).pop(true);
      }
    } else {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = [
      if (widget.isCoach && v.athleteName.isNotEmpty) v.athleteName,
      if (v.exerciseName.isNotEmpty) v.exerciseName,
    ].join(' · ');

    if (widget.embedded) {
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(title.isEmpty ? tr('운동 영상') : title),
          actions: [
            IconButton(
              tooltip: tr('삭제'),
              onPressed: () => _delete(v),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        body: _wideBody(),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(title.isEmpty ? tr('운동 영상') : title),
        actions: [
          IconButton(
            tooltip: tr('삭제'),
            onPressed: () => _delete(v),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          MaxWidth(
            width: 640,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ..._infoSection(),
                ..._feedbackSection(),
                ..._composerSection(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ───────── 화면 조각 (휴대폰 · PC 공용) ─────────

  List<Widget> _infoSection({bool inlinePlayer = false}) => [
                // 원본 영상 + 맥락
                DarkCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(v.contextLabel,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800)),
                      if (v.isTrimmed)
                        Text(v.trimLabel,
                            style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                      const SizedBox(height: 2),
                      Text(
                        tr('{0}{1}올림 {2}', [widget.isCoach && v.athleteName.isNotEmpty ? '${v.athleteName} · ' : '', v.programTitle.isNotEmpty ? '${v.programTitle} · ' : '', fmtDateTime(v.createdAt)]),
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                      if (v.note.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text('💬 ${v.note}'),
                      ],
                      const SizedBox(height: 10),
                      _planVsActual(),
                      const SizedBox(height: 12),
                      if (v.isDeleted)
                        Text(tr('🗑 애슬릿이 삭제한 영상이에요. (피드백은 남아 있어요)'),
                            style: TextStyle(color: AppColors.textMuted)),
                      if (v.isExpired && !v.isDeleted)
                        Text(
                            tr('⌛ 보관 기간({0}일)이 지나 영상 파일이 정리됐어요. 기록·피드백·속도 분석 결과는 남아 있어요.',
                                [AppConfig.videoRetentionDays]),
                            style: TextStyle(color: AppColors.textMuted)),
                      if (_expiryNote() != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(_expiryNote()!, style: TextStyle(color: AppColors.warn, fontSize: 12)),
                        ),
                      if (v.hasVideo && !inlinePlayer)
                        FilledButton.icon(
                          onPressed: () => openVideo(context, v,
                              title: v.contextLabel, analysis: _analysisData, hud: _hud),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(tr('영상 보기')),
                        ),
                    ],
                  ),
                ),
                if (!v.isDeleted && (v.hasVideo || _analysis != null)) _analysisCard(),
  ];

  List<Widget> _feedbackSection() => [
                SectionTitle(tr('코치 피드백 {0}', [_feedback?.length ?? ''])),
                if (_error != null)
                  ErrorRetry(error: _error!, onRetry: _load)
                else if (_feedback == null)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: InfinityLoader()),
                  )
                else if (_feedback!.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      widget.isCoach
                          ? tr('아직 피드백이 없어요. 아래에서 남겨 주세요.')
                          : tr('아직 피드백이 없어요. 코치가 확인하면 여기에 표시돼요.'),
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  )
                else
                  for (final f in _feedback!)
                    DarkCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.sports_rounded,
                                  color: AppColors.neon, size: 18),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tr('코치 피드백 · {0}', [fmtDateTime(f.createdAt)]),
                                        style: TextStyle(
                                            color: AppColors.textMuted)),
                                    Text(tr('↳ {0} 영상', [v.contextLabel]),
                                        style: TextStyle(
                                            color: AppColors.neonSoft,
                                            fontSize: 12)),
                                  ],
                                ),
                              ),
                              if (!widget.isCoach && f.athleteSeenAt == null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppColors.neon,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text('NEW',
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.white)),
                                ),
                              IconButton(
                                tooltip: tr('피드백 삭제'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _delete(f),
                                icon: Icon(Icons.delete_outline,
                                    size: 20, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                          if (f.note.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(f.note, style: const TextStyle(fontSize: 15)),
                          ],
                          if (f.hasVideo) ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: () => openVideo(context, f,
                                  title: tr('피드백 · {0}', [v.contextLabel])),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(tr('피드백 영상 보기')),
                            ),
                          ],
                        ],
                      ),
                    ),

  ];

  List<Widget> _composerSection() => [
                // 코치: 피드백 작성
                if (widget.isCoach) ...[
                  SectionTitle(tr('피드백 남기기')),
                  DarkCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _noteController,
                          maxLines: 3,
                          decoration: InputDecoration(
                            hintText: tr('예) 바텀에서 무릎이 안으로 모여요. 발끝 방향으로 밀어 주세요.'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: _sending ? null : () => _send(),
                              icon: const Icon(Icons.send_rounded),
                              label: Text(tr('글로 보내기')),
                            ),
                            VideoPickButtons(
                              busy: _sending,
                              uploadLabel: tr('피드백 영상 올리기'),
                              onPicked: (p) => _send(picked: p),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(tr('영상과 함께 보내면 위에 쓴 글도 같이 전달돼요.'),
                            style: TextStyle(
                                color: AppColors.textMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
  ];

  /// 자주 쓰는 피드백 문구 (누르면 입력칸에 추가)
  Widget _quickPhrases() {
    final phrases = [
      tr('👍 좋아요'),
      tr('무릎은 발끝 방향으로'),
      tr('복압 끝까지 유지'),
      tr('내려갈 때 천천히'),
      tr('바 경로가 앞으로 흘러요'),
      tr('가동범위 조금 더'),
    ];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final t in phrases)
          ActionChip(
            label: Text(t, style: const TextStyle(fontSize: 12)),
            onPressed: () {
              final cur = _noteController.text.trim();
              _noteController.text = cur.isEmpty ? t : '$cur\n$t';
            },
          ),
      ],
    );
  }

  /// PC 화면: 가운데 영상·피드백 | 오른쪽 피드백 작성
  Widget _wideBody() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            children: [
              if (v.hasVideo && v.storagePath != null)
                _InlinePlayer(
                  // 분석 결과가 생기면 플레이어를 새로 만들어 겹쳐 보기 켜기
                  key: ValueKey('${v.id}-${_analysisData != null}'),
                  video: v,
                  analysis: _analysisData,
                  hud: _hud,
                ),
              const SizedBox(height: 12),
              ..._infoSection(inlinePlayer: true),
              ..._feedbackSection(),
            ],
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: AppColors.line),
        SizedBox(
          width: 360,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
            children: [
              if (widget.isCoach) ...[
                ..._composerSection(),
                const SizedBox(height: 12),
                Text(tr('자주 쓰는 문구'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                const SizedBox(height: 6),
                _quickPhrases(),
              ] else
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(tr('코치 피드백을 기다리는 중이에요.'),
                      style: TextStyle(color: AppColors.textMuted)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 이 영상의 세트(또는 전체)에 대한 계획 vs 실제 기록
  Widget _planVsActual() {
    final plan = v.plan;
    final logs = v.setNo != null
        ? [if (_setLogs[v.setNo] != null) _setLogs[v.setNo]!]
        : (_setLogs.values.toList()..sort((a, b) => a.setNo.compareTo(b.setNo)));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (plan != null && plan.summary.isNotEmpty)
            Text(tr('계획: {0}', [plan.summary]),
                style: TextStyle(color: AppColors.neonSoft)),
          if (plan != null && plan.memo.isNotEmpty)
            Text(tr('코치 메모: {0}', [plan.memo]),
                style: TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: 4),
          if (logs.isEmpty)
            Text(tr('실제 기록: 아직 없음'),
                style: TextStyle(color: AppColors.textMuted))
          else
            for (final l in logs)
              Text(
                tr('실제 {0}세트: {1}{2}', [l.setNo, l.summary.isEmpty ? '-' : l.summary, l.done ? ' ✓' : '']),
              ),
          if (_feedback == null)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }
}

/// 영상·피드백 삭제 메뉴 (코치·애슬릿 공용)
///  · 내가 올린 것: 모두에게서 삭제 / 나에게서 삭제
///  · 받은 것: 나에게서 삭제
/// 반환: 'delete'(모두에게서) / 'hide'(나에게서) / null(취소)
Future<String?> showVideoDeleteMenu(BuildContext context, VideoItem item) async {
  final mine = VideoService.isMine(item) && !item.isDeleted;
  final what = item.isFeedback ? tr('피드백') : tr('영상');
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.surface,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(tr('{0} 삭제', [what]),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          if (mine)
            FadeIn(child: ListTile(
              leading: Icon(Icons.delete_forever_rounded, color: AppColors.danger),
              title: Text(tr('모두에게서 삭제'), style: TextStyle(color: AppColors.danger)),
              subtitle: Text(
                  item.isFeedback
                      ? tr('상대방 화면에서도 사라지고 영상 파일도 지워져요.')
                      : tr('영상 파일이 지워져요. 받은 피드백은 "삭제된 영상"과 함께 남아요.'),
                  style: TextStyle(color: AppColors.textMuted)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            )),
          FadeIn(child: ListTile(
            leading: const Icon(Icons.visibility_off_rounded),
            title: Text(tr('나에게서 삭제')),
            subtitle: Text(tr('내 화면에서만 사라지고, 상대방 화면에는 남아요.'),
                style: TextStyle(color: AppColors.textMuted)),
            onTap: () => Navigator.pop(ctx, 'hide'),
          )),
          FadeIn(child: ListTile(
            leading: const Icon(Icons.close_rounded),
            title: Text(tr('취소')),
            onTap: () => Navigator.pop(ctx),
          )),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return null;
  try {
    if (action == 'delete') {
      await VideoService.delete(item);
    } else {
      await VideoService.hide(item);
    }
    if (context.mounted) {
      showMessage(context, action == 'delete' ? tr('{0}을(를) 삭제했어요.', [what]) : tr('내 화면에서 {0}을(를) 지웠어요.', [what]));
    }
    return action;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e));
    return null;
  }
}


/// PC 화면: 영상 바로 재생 (목록 옆)
class _InlinePlayer extends StatefulWidget {
  const _InlinePlayer({super.key, required this.video, this.analysis, this.hud});
  final VideoItem video;
  final AnalysisData? analysis;
  final SetHudInfo? hud;

  @override
  State<_InlinePlayer> createState() => _InlinePlayerState();
}

class _InlinePlayerState extends State<_InlinePlayer> {
  late final Future<String> _url = VideoService.playUrl(widget.video.storagePath!);

  /// 크게 보기 (창 높이에 맞춤)
  bool _large = false;

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    // 분석 결과가 있으면 속도 그래프 자리만큼 더 크게
    final base = widget.analysis != null ? 520.0 : 460.0;
    final h = _large ? (screenH - 120).clamp(base, 2000.0) : base;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: h,
        child: FutureBuilder<String>(
          future: _url,
          builder: (context, snap) {
            if (snap.hasError) {
              return Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: Text(tr('영상을 열지 못했어요.'),
                    style: TextStyle(color: AppColors.textMuted)),
              );
            }
            if (!snap.hasData) {
              return Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: const InfinityLoader(),
              );
            }
            return VideoPlayerScreen(
              url: snap.data!,
              title: widget.video.contextLabel,
              startMs: widget.video.trimStartMs,
              endMs: widget.video.trimEndMs,
              embedded: true,
              large: _large,
              onToggleSize: () => setState(() => _large = !_large),
              analysis: widget.analysis,
              hud: widget.hud,
            );
          },
        ),
      ),
    );
  }
}
