import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/video_detail_screen.dart';
import '../services/video_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import 'video_widgets.dart';
import '../i18n/i18n.dart';
import 'motion.dart';

/// 영상 목록 (코치 피드백 탭 / 애슬릿 내 영상 탭 공용)
class VideoListView extends StatefulWidget {
  const VideoListView({super.key, required this.isCoach});

  final bool isCoach;

  @override
  State<VideoListView> createState() => _VideoListViewState();
}

class _VideoListViewState extends State<VideoListView> {
  late Future<List<VideoItem>> _future = _fetch();

  /// PC 화면(코치)에서 오른쪽에 열어 둔 영상
  VideoItem? _selected;

  /// 넓은 화면(코치)이라 PC 화면을 쓸 수 있는지
  bool get _canPc => widget.isCoach && MediaQuery.sizeOf(context).width >= 1100;

  /// PC 화면 켜짐 (상단 스위치, 기기에 저장)
  bool _pcMode = true;
  static const _pcKey = 'feedback_pc_mode';

  bool get _wide => _canPc && _pcMode;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final v = prefs.getBool(_pcKey);
      if (v != null && mounted) setState(() => _pcMode = v);
    }).catchError((_) {});
  }

  void _setPcMode(bool v) {
    setState(() {
      _pcMode = v;
      if (!v) _selected = null;
    });
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool(_pcKey, v))
        .catchError((_) => false);
  }

  /// PC 화면 켜기/끄기 줄 (넓은 화면에서만)
  Widget _pcSwitchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
        child: Row(
          children: [
            const Spacer(),
            Icon(Icons.desktop_windows_rounded, size: 18, color: AppColors.textMuted),
            const SizedBox(width: 6),
            Text(tr('PC 화면'), style: const TextStyle(fontSize: 13)),
            Switch(value: _pcMode, onChanged: _setPcMode),
          ],
        ),
      );

  Future<List<VideoItem>> _fetch() =>
      widget.isCoach ? VideoService.forCoach() : VideoService.forAthlete();

  Future<void> _reload() async {
    setState(() => _future = _fetch());
    await _future;
  }

  Future<void> _open(VideoItem v) async {
    // PC 화면: 목록 옆에 바로 열기
    if (_wide) {
      setState(() => _selected = v);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => VideoDetailScreen(video: v, isCoach: widget.isCoach),
    ));
    _reload();
  }

  Future<void> _delete(VideoItem v) async {
    final r = await showVideoDeleteMenu(context, v);
    if (r != null) _reload();
  }

  Widget _badge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.neon,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: AppColors.white)),
      );

  Widget _tile(VideoItem v) {
    final isNew = widget.isCoach && v.coachSeenAt == null;
    final hasNewFeedback = !widget.isCoach && v.newFeedbackCount > 0;
    final selected = _wide && _selected?.id == v.id;
    final card = _tileCard(v, isNew, hasNewFeedback);
    if (!selected) return card;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.neon, width: 1.5),
      ),
      child: card,
    );
  }

  Widget _tileCard(VideoItem v, bool isNew, bool hasNewFeedback) {
    return DarkCard(
      onTap: () => _open(v),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.neon.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
                v.isDeleted || v.isExpired
                    ? Icons.videocam_off_rounded
                    : v.hasVideo
                        ? Icons.play_arrow_rounded
                        : Icons.notes_rounded,
                color: AppColors.neon,
                size: 30),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.isCoach && v.athleteName.isNotEmpty)
                  Text(v.athleteName,
                      style: TextStyle(
                          color: AppColors.neonSoft,
                          fontWeight: FontWeight.w700)),
                Row(
                  children: [
                    Flexible(
                      child: Text(v.contextLabel,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 15)),
                    ),
                    if (isNew) ...[const SizedBox(width: 8), _badge('NEW')],
                  ],
                ),
                Text(
                  tr('{0}올림 {1}{2}', [v.isDeleted ? tr('삭제된 영상 · ') : '', fmtDateTime(v.createdAt), v.note.isNotEmpty ? ' · ${v.note}' : '']),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                v.feedbackCount > 0 ? tr('피드백 {0}', [v.feedbackCount]) : tr('피드백 전'),
                style: TextStyle(
                  color: v.feedbackCount > 0
                      ? AppColors.neon
                      : AppColors.textMuted,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (hasNewFeedback) ...[
                const SizedBox(height: 4),
                _badge(tr('새 피드백 {0}', [v.newFeedbackCount])),
              ],
            ],
          ),
          // 코치·애슬릿 모두: 삭제 메뉴 (내 영상은 모두에게서 / 받은 영상은 나에게서)
          IconButton(
            tooltip: tr('삭제'),
            onPressed: () => _delete(v),
            icon: Icon(Icons.delete_outline_rounded,
                color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<VideoItem>>(
      future: _future,
      builder: (context, snap) {
        // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
          return const LoadingView();
        }
        if (snap.hasError) {
          return ErrorRetry(error: snap.error!, onRetry: _reload);
        }
        final videos = snap.data!;
        if (videos.isEmpty) {
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              children: [
                const SizedBox(height: 80),
                EmptyState(
                  icon: Icons.video_library_rounded,
                  title: widget.isCoach ? tr('아직 받은 영상이 없어요') : tr('아직 올린 영상이 없어요'),
                  subtitle: widget.isCoach
                      ? tr('애슬릿이 오늘 운동 화면에서 영상을 올리면 여기에 표시돼요.')
                      : tr('오늘 운동 탭의 종목 카드에서 촬영하거나 업로드할 수 있어요.'),
                ),
              ],
            ),
          );
        }
        // 코치: 아직 안 본 영상 / 애슬릿: 새 피드백이 온 영상 → 위에 모음
        bool isFresh(VideoItem v) => widget.isCoach
            ? v.coachSeenAt == null
            : v.newFeedbackCount > 0;
        final fresh = videos.where(isFresh).toList();
        final rest = videos.where((v) => !isFresh(v)).toList();
        final listView = RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (fresh.isNotEmpty) ...[
                      SectionTitle(widget.isCoach
                          ? tr('새 영상 {0}', [fresh.length])
                          : tr('새 피드백이 온 영상 {0}', [fresh.length])),
                      for (final v in fresh) _tile(v),
                    ],
                    if (rest.isNotEmpty) ...[
                      SectionTitle(widget.isCoach ? tr('확인한 영상') : tr('내 운동 영상')),
                      for (final v in rest) _tile(v),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
        if (!_wide) {
          if (!_canPc) return listView;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_pcSwitchBar(), Expanded(child: listView)],
          );
        }
        // PC 화면: 왼쪽 영상 목록 | 오른쪽 영상 · 피드백
        VideoItem? sel = _selected;
        for (final x in videos) {
          if (x.id == _selected?.id) sel = x; // 최신 정보로
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 420,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [_pcSwitchBar(), Expanded(child: listView)],
              ),
            ),
            VerticalDivider(width: 1, thickness: 1, color: AppColors.line),
            Expanded(
              child: sel == null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.smart_display_rounded,
                              size: 56, color: AppColors.textMuted),
                          const SizedBox(height: 10),
                          Text(tr('왼쪽에서 영상을 고르면 여기서 바로 보고 피드백할 수 있어요.'),
                              style: TextStyle(color: AppColors.textMuted)),
                        ],
                      ),
                    )
                  : VideoDetailScreen(
                      key: ValueKey(sel.id),
                      video: sel,
                      isCoach: true,
                      embedded: true,
                      onChanged: _reload,
                      onClosed: () {
                        setState(() => _selected = null);
                        _reload();
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
