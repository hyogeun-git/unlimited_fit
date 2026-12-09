import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../theme/app_colors.dart';
import '../widgets/local_video.dart';
import '../i18n/i18n.dart';
import '../widgets/motion.dart';

/// 자를 구간 (밀리초). 둘 다 null이면 전체
class VideoTrim {
  const VideoTrim(this.startMs, this.endMs);
  final int? startMs;
  final int? endMs;

  static const none = VideoTrim(null, null);
  bool get isTrimmed => startMs != null || endMs != null;
}

String fmtClock(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  final t = (d.inMilliseconds.remainder(1000) ~/ 100);
  return '$m:$s.$t';
}

/// 올리기 전에 앞뒤 자르기: 시작·끝을 정하면 그 구간만 재생돼요
/// 돌려줌: VideoTrim (자르지 않으면 VideoTrim.none), 취소하면 null
class VideoTrimScreen extends StatefulWidget {
  const VideoTrimScreen({super.key, required this.file});

  final XFile file;

  @override
  State<VideoTrimScreen> createState() => _VideoTrimScreenState();
}

class _VideoTrimScreenState extends State<VideoTrimScreen> {
  late final VideoPlayerController _c = localVideoController(widget.file);
  Object? _error;
  RangeValues? _range; // 밀리초
  double get _total => _c.value.duration.inMilliseconds.toDouble();

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _range = RangeValues(0, _total));
      _c.setLooping(false);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = e);
    });
    _c.addListener(_tick);
  }

  /// 미리보기: 끝 지점에 닿으면 시작으로 돌아가 반복
  void _tick() {
    final r = _range;
    if (r != null && _c.value.isPlaying && _c.value.position.inMilliseconds >= r.end) {
      _c.seekTo(Duration(milliseconds: r.start.round()));
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_tick);
    _c.dispose();
    super.dispose();
  }

  void _setRange(RangeValues r) {
    // 최소 1초는 남기기
    if (r.end - r.start < 1000) return;
    final movedStart = _range == null || r.start != _range!.start;
    setState(() => _range = r);
    _c.seekTo(Duration(milliseconds: (movedStart ? r.start : r.end - 300).clamp(0, _total).round()));
  }

  void _markStart() {
    final pos = _c.value.position.inMilliseconds.toDouble();
    final r = _range!;
    if (r.end - pos < 1000) return;
    setState(() => _range = RangeValues(pos, r.end));
  }

  void _markEnd() {
    final pos = _c.value.position.inMilliseconds.toDouble();
    final r = _range!;
    if (pos - r.start < 1000) return;
    setState(() => _range = RangeValues(r.start, pos));
  }

  void _togglePlay() {
    final r = _range!;
    if (_c.value.isPlaying) {
      _c.pause();
    } else {
      final pos = _c.value.position.inMilliseconds;
      if (pos < r.start || pos >= r.end - 100) {
        _c.seekTo(Duration(milliseconds: r.start.round()));
      }
      _c.play();
    }
  }

  void _finish({required bool trimmed}) {
    _c.pause();
    if (!trimmed || _range == null) {
      Navigator.of(context).pop(VideoTrim.none);
      return;
    }
    final r = _range!;
    final start = r.start.round() < 200 ? null : r.start.round();
    final end = (_total - r.end) < 200 ? null : r.end.round();
    Navigator.of(context).pop(VideoTrim(start, end));
  }

  @override
  Widget build(BuildContext context) {
    final v = _c.value;
    final r = _range;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(tr('앞뒤 자르기')),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(tr('이 기기에서는 미리보기를 열 수 없어요.\n자르지 않고 올릴 수 있어요.'),
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(VideoTrim.none),
                      child: Text(tr('그대로 올리기')),
                    ),
                  ],
                ),
              ),
            )
          : (!v.isInitialized || r == null)
              ? const Center(child: InfinityLoader())
              : SafeArea(
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: v.aspectRatio,
                            child: GestureDetector(
                              onTap: _togglePlay,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  VideoPlayer(_c),
                                  if (!v.isPlaying)
                                    const Icon(Icons.play_circle_fill_rounded,
                                        size: 64, color: Colors.white70),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Container(
                        color: AppColors.surface,
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Text(tr('시작 {0}', [fmtClock(Duration(milliseconds: r.start.round()))]),
                                    style: const TextStyle(fontWeight: FontWeight.w700)),
                                const Spacer(),
                                Text(tr('길이 {0}', [fmtClock(Duration(milliseconds: (r.end - r.start).round()))]),
                                    style: TextStyle(color: AppColors.neon, fontWeight: FontWeight.w800)),
                                const Spacer(),
                                Text(tr('끝 {0}', [fmtClock(Duration(milliseconds: r.end.round()))]),
                                    style: const TextStyle(fontWeight: FontWeight.w700)),
                              ],
                            ),
                            RangeSlider(
                              values: r,
                              min: 0,
                              max: _total,
                              onChanged: _setRange,
                            ),
                            // 지금 재생 위치
                            Text(tr('지금 {0} / {1}', [fmtClock(v.position), fmtClock(v.duration)]),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: _markStart,
                                    child: Text(tr('여기서 시작'), maxLines: 1),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                IconButton.filled(
                                  onPressed: _togglePlay,
                                  icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: _markEnd,
                                    child: Text(tr('여기서 끝'), maxLines: 1),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextButton(
                                    onPressed: () => _finish(trimmed: false),
                                    child: Text(tr('자르지 않고 올리기')),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: FilledButton(
                                    onPressed: () => _finish(trimmed: true),
                                    child: Text(tr('이 구간으로 올리기')),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(tr('파일은 그대로 올라가고, 볼 때 고른 구간만 재생돼요.'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppColors.textMuted, fontSize: 11)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}
