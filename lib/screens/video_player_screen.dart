import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../theme/app_colors.dart';
import '../i18n/i18n.dart';
import '../models/analysis_labels.dart';
import '../models/video_analysis.dart';
import '../widgets/analysis_charts.dart';
import '../widgets/analysis_overlay.dart';
import '../widgets/set_hud.dart';
import '../widgets/motion.dart';

/// 앱 안에서 영상 재생 (안드로이드 / iOS / 웹)
class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.url,
    this.title = '영상', // i18n-ignore
    this.startMs,
    this.endMs,
    this.embedded = false,
    this.fullscreen = false,
    this.large = false,
    this.onToggleSize,
    this.initialPositionMs,
    this.initialTrimOn,
    this.initialSpeed,
    this.autoPlay = true,
    this.analysis,
    this.hud,
  });

  /// 영상 속 세트 카드 (종목 · 목표/실제 무게·횟수)
  final SetHudInfo? hud;

  /// 영상 분석 결과 (있으면 스켈레톤·바 경로를 겹쳐 그림)
  final AnalysisData? analysis;

  /// 전체 화면으로 띄운 플레이어 (닫으면 재생 위치를 돌려줌)
  final bool fullscreen;

  /// 화면 안 플레이어 크기 (크게 / 기본) 전환
  final bool large;
  final VoidCallback? onToggleSize;

  /// 이어 보기용 시작 위치 / 구간 / 속도
  final int? initialPositionMs;
  final bool? initialTrimOn;
  final double? initialSpeed;
  final bool autoPlay;

  /// 다른 화면 안에 넣어 보여줄 때 (뒤로 가기 버튼 없음, 제목 작게)
  final bool embedded;

  final String url;
  final String title;

  /// 앞뒤 자른 구간 (없으면 전체 재생)
  final int? startMs;
  final int? endMs;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  // 분석 겹쳐 보기 켜기/끄기
  bool _showSkeleton = true;
  bool _showBar = true;
  bool _showAngles = false; // (예전 분석) 대각선 영상 각도 - 지금은 옆모습만 각도 표시
  bool _showChart = true; // 속도 그래프·렙 막대
  bool _showHud = true; // 세트 카드
  // 보여 줄 관절 (종목별 기본: 스쿼트·데드 다리, 벤치·덤벨·맨몸 팔, 나머지 전신)
  late String _joints = defaultJoints(widget.analysis?.exercise);

  late final VideoPlayerController _controller;
  Object? _error;
  late double _speed = widget.initialSpeed ?? 1.0;
  final _focus = FocusNode();

  /// true면 자른 구간만 재생 (끄면 원본 전체)
  late bool _trimOn =
      widget.initialTrimOn ?? (widget.startMs != null || widget.endMs != null);
  bool get _hasTrim => widget.startMs != null || widget.endMs != null;
  Duration get _start => Duration(milliseconds: _trimOn ? (widget.startMs ?? 0) : 0);
  Duration? get _end => _trimOn && widget.endMs != null ? Duration(milliseconds: widget.endMs!) : null;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _controller.initialize().then((_) async {
      if (!mounted) return;
      final first = widget.initialPositionMs != null
          ? Duration(milliseconds: widget.initialPositionMs!)
          : _start;
      if (first > Duration.zero) await _controller.seekTo(first);
      if (_speed != 1.0) await _controller.setPlaybackSpeed(_speed);
      if (!mounted) return;
      setState(() {});
      if (widget.autoPlay) _controller.play();
    }).catchError((Object e) {
      if (mounted) setState(() => _error = e);
    });
    _controller.addListener(_onTick);
  }

  void _onTick() {
    // 자른 구간 끝에 닿으면 구간 처음으로 돌아가 반복
    final end = _end;
    final v = _controller.value;
    if (end != null && v.isPlaying && v.position >= end) {
      _controller.seekTo(_start);
    }
    if (mounted) setState(() {});
  }

  void _toggleTrim() {
    setState(() => _trimOn = !_trimOn);
    _controller.seekTo(_start);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _togglePlay() {
    final v = _controller.value;
    v.isPlaying ? _controller.pause() : _controller.play();
  }

  /// 화면 안 플레이어 → 창 전체로 크게 (같은 위치에서 이어 보기)
  Future<void> _openFullscreen() async {
    final v = _controller.value;
    if (!v.isInitialized) return;
    final wasPlaying = v.isPlaying;
    await _controller.pause();
    if (!mounted) return;
    final res = await Navigator.of(context).push<(Duration, bool, bool, double)>(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, __, ___) => VideoPlayerScreen(
          url: widget.url,
          title: widget.title,
          startMs: widget.startMs,
          endMs: widget.endMs,
          fullscreen: true,
          initialPositionMs: v.position.inMilliseconds,
          initialTrimOn: _trimOn,
          initialSpeed: _speed,
          autoPlay: wasPlaying,
          analysis: widget.analysis,
          hud: widget.hud,
        ),
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );
    if (!mounted || res == null) return;
    final (pos, playing, trimOn, speed) = res;
    setState(() {
      _trimOn = trimOn;
      _speed = speed;
    });
    await _controller.setPlaybackSpeed(speed);
    await _controller.seekTo(pos);
    if (playing) _controller.play();
  }

  /// 전체 화면 닫기 (지금 위치 / 재생 상태를 돌려줌)
  void _closeFullscreen() {
    final v = _controller.value;
    Navigator.of(context).pop((v.position, v.isPlaying, _trimOn, _speed));
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// 자세 확인용: 느리게 보기
  void _cycleSpeed() {
    const speeds = [1.0, 0.5, 0.25];
    final next = speeds[(speeds.indexOf(_speed) + 1) % speeds.length];
    _controller.setPlaybackSpeed(next);
    setState(() => _speed = next);
  }

  void _seekBy(Duration delta) {
    var pos = _controller.value.position + delta;
    if (pos < _start) pos = _start;
    final end = _end;
    if (end != null && pos > end) pos = end;
    _controller.seekTo(pos);
  }

  /// 영상 안 왼쪽 위: 세트 카드 (영상 크기에 맞춰 글자 크기 조절)
  Widget _hudPanel(AnalysisData data) {
    return Positioned.fill(
      child: LayoutBuilder(builder: (context, box) {
        final s = (box.maxWidth / 380).clamp(0.7, 1.25).toDouble();
        return Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.all(8 * s),
            child: IgnorePointer(
              child: PlaybackBuilder(
                controller: _controller,
                builder: (context, sec) => SetHud(info: widget.hud, data: data, sec: sec, scale: s),
              ),
            ),
          ),
        );
      }),
    );
  }

  /// 영상 안 왼쪽 아래: 속도 그래프 + 렙별 속도 막대 (반투명). 그래프를 누르면 그 시간으로 이동
  Widget _chartPanel(AnalysisData data) {
    return Positioned.fill(
      child: LayoutBuilder(builder: (context, box) {
        final w = math.min(320.0, box.maxWidth * 0.58);
        return Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Container(
              width: w,
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              decoration: BoxDecoration(
                color: SetHud.surface.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: SetHud.neon.withValues(alpha: 0.28)),
              ),
              child: PlaybackBuilder(
                controller: _controller,
                builder: (context, sec) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(data.isRel ? tr('상대 속도 (가장 빠른 렙 = 100%)') : tr('바 속도 m/s'),
                        style: const TextStyle(color: SetHud.muted, fontSize: 9, fontWeight: FontWeight.w800)),
                    VelocityChart(
                      data: data,
                      sec: sec,
                      onVideo: true,
                      height: (w * 0.3).clamp(48.0, 96.0),
                      onSeek: (t) => _controller.seekTo(Duration(milliseconds: (t * 1000).round())),
                    ),
                    if (data.reps.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(tr('렙별 평균 속도'),
                          style: const TextStyle(color: SetHud.muted, fontSize: 9, fontWeight: FontWeight.w800)),
                    ],
                    if (data.reps.isNotEmpty)
                      RepBars(
                        reps: data.reps,
                        current: data.repAt(sec),
                        onVideo: true,
                        height: (w * 0.22).clamp(40.0, 72.0),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = _controller.value;
    // 영상 화면은 라이트 모드에서도 항상 어둡게 (글씨/아이콘이 잘 보이게)
    final dark = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      colorScheme: ColorScheme.dark(primary: AppColors.neon),
    );
    final scaffold = Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: !widget.embedded && !widget.fullscreen,
        toolbarHeight: widget.embedded ? 44 : null,
        title: Text(tr(widget.title),
            style: widget.embedded ? const TextStyle(fontSize: 14) : null),
        actions: [
          if (_hasTrim)
            TextButton.icon(
              onPressed: _toggleTrim,
              icon: Icon(_trimOn ? Icons.content_cut_rounded : Icons.movie_rounded,
                  size: 18, color: AppColors.neon),
              label: Text(_trimOn ? tr('자른 구간') : tr('원본 전체'),
                  style: TextStyle(color: AppColors.neon)),
            ),
          if (widget.onToggleSize != null)
            IconButton(
              tooltip: widget.large ? tr('작게 보기') : tr('크게 보기'),
              onPressed: widget.onToggleSize,
              icon: Icon(widget.large
                  ? Icons.unfold_less_rounded
                  : Icons.unfold_more_rounded),
            ),
          if (widget.embedded)
            IconButton(
              tooltip: tr('전체 화면'),
              onPressed: _openFullscreen,
              icon: const Icon(Icons.fullscreen_rounded),
            ),
          if (widget.fullscreen)
            IconButton(
              tooltip: tr('전체 화면 닫기 (Esc)'),
              onPressed: _closeFullscreen,
              icon: const Icon(Icons.fullscreen_exit_rounded),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: _error != null
          ? Center(
              child: Text(tr('영상을 재생하지 못했어요.\n{0}', [_error]),
                  textAlign: TextAlign.center))
          : !v.isInitialized
              ? const Center(child: InfinityLoader())
              : Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: v.aspectRatio,
                          child: GestureDetector(
                            onTap: _togglePlay,
                            // 더블클릭: 전체 화면 열기 / 닫기
                            onDoubleTap: widget.embedded
                                ? _openFullscreen
                                : widget.fullscreen
                                    ? _closeFullscreen
                                    : null,
                            child: widget.analysis == null
                                ? VideoPlayer(_controller)
                                : Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      VideoPlayer(_controller),
                                      AnalysisOverlay(
                                        controller: _controller,
                                        data: widget.analysis!,
                                        showSkeleton: _showSkeleton,
                                        showBar: _showBar,
                                        showAngles: _showAngles,
                                        showBadge: false,
                                        joints: _joints,
                                      ),
                                      // 세트 카드: 영상 왼쪽 위
                                      if (_showHud) _hudPanel(widget.analysis!),
                                      // 속도 그래프·렙 막대: 영상 왼쪽 아래 구석에 반투명하게
                                      if (_showChart) _chartPanel(widget.analysis!),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.analysis != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            FilterChip(
                              label: Text(tr('관절')),
                              avatar: const Icon(Icons.accessibility_new_rounded, size: 16),
                              selected: _showSkeleton,
                              onSelected: (x) => setState(() => _showSkeleton = x),
                            ),
                            if (_showSkeleton)
                              for (final j in const ['arms', 'legs', 'full'])
                                ChoiceChip(
                                  label: Text(jointsLabel(j)),
                                  selected: _joints == j,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => setState(() => _joints = j),
                                ),
                            FilterChip(
                              label: Text(tr('바 경로·속도')),
                              avatar: const Icon(Icons.timeline_rounded, size: 16),
                              selected: _showBar,
                              onSelected: (x) => setState(() => _showBar = x),
                            ),
                            FilterChip(
                              label: Text(tr('세트 정보')),
                              avatar: const Icon(Icons.fitness_center_rounded, size: 16),
                              selected: _showHud,
                              onSelected: (x) => setState(() => _showHud = x),
                            ),
                            FilterChip(
                              label: Text(tr('속도 그래프')),
                              avatar: const Icon(Icons.show_chart_rounded, size: 16),
                              selected: _showChart,
                              onSelected: (x) => setState(() => _showChart = x),
                            ),
                          ],
                        ),
                      ),
                    VideoProgressIndicator(
                      _controller,
                      allowScrubbing: true,
                      colors: VideoProgressColors(
                        playedColor: AppColors.neon,
                        bufferedColor: Colors.white24,
                        backgroundColor: Colors.white10,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => _seekBy(const Duration(seconds: -3)),
                            icon: const Icon(Icons.replay_5_rounded),
                          ),
                          IconButton(
                            iconSize: 40,
                            onPressed: () => v.isPlaying
                                ? _controller.pause()
                                : _controller.play(),
                            icon: Icon(v.isPlaying
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_fill_rounded),
                            color: AppColors.neon,
                          ),
                          IconButton(
                            onPressed: () => _seekBy(const Duration(seconds: 3)),
                            icon: const Icon(Icons.forward_5_rounded),
                          ),
                          const SizedBox(width: 8),
                          Text('${_fmt(v.position)} / ${_fmt(v.duration)}'),
                          const Spacer(),
                          TextButton(
                            onPressed: _cycleSpeed,
                            child: Text(tr('{0}x 속도', [_speed == 1.0 ? '1' : _speed]),
                                style: TextStyle(color: AppColors.neon)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
    Widget body = Theme(data: dark, child: scaffold);
    if (widget.fullscreen) {
      // PC 단축키: Esc 닫기 / Space 재생·정지 / ←→ 3초 이동
      body = CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _closeFullscreen,
          const SingleActivator(LogicalKeyboardKey.space): _togglePlay,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _seekBy(const Duration(seconds: -3)),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _seekBy(const Duration(seconds: 3)),
        },
        child: Focus(focusNode: _focus, autofocus: true, child: body),
      );
    }
    return body;
  }
}
