import 'package:flutter/material.dart';

import '../models/user_mode.dart';
import '../services/notification_service.dart';
import '../services/video_service.dart';
import '../theme/app_colors.dart';
import '../widgets/common.dart';
import '../widgets/neon_widgets.dart';
import '../widgets/video_widgets.dart';
import 'video_detail_screen.dart';
import '../i18n/i18n.dart';
import '../widgets/motion.dart';

/// 알림을 눌렀을 때 이동할 곳 (모드 + 탭 번호)
class NotificationTarget {
  const NotificationTarget(this.mode, this.tab);
  final UserMode mode;
  final int tab;
}

/// 🔔 알림 목록
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.mode});

  /// 지금 보고 있는 모드 (이 모드 알림을 먼저 보여줌)
  final UserMode mode;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late Future<List<AppNotification>> _future = NotificationService.list();
  bool _onlyThisMode = true;

  void _reload() => setState(() => _future = NotificationService.list());

  static const _icons = {
    'request': Icons.person_add_alt_1_rounded,
    'accepted': Icons.handshake_rounded,
    'rejected': Icons.block_rounded,
    'ended': Icons.logout_rounded,
    'video': Icons.videocam_rounded,
    'feedback': Icons.rate_review_rounded,
    'program': Icons.assignment_rounded,
    'payment': Icons.credit_card_rounded,
    'nutrition': Icons.restaurant_rounded,
    'record': Icons.emoji_events_rounded,
    'analysis': Icons.query_stats_rounded,
  };

  Future<void> _markAll() async {
    try {
      await NotificationService.markAllRead(widget.mode.name);
      Badges.refresh();
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, tr('처리하지 못했어요: {0}', [e]));
    }
  }

  Future<void> _delete(AppNotification n) async {
    try {
      await NotificationService.delete(n.id);
      Badges.refresh();
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _deleteAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('알림 모두 지우기')),
        content: Text(tr('{0} 모드 알림을 모두 지울까요?', [widget.mode.korean])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('모두 지우기'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await NotificationService.deleteAll(widget.mode.name);
      Badges.refresh();
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _open(AppNotification n) async {
    if (!n.isRead) {
      NotificationService.markRead(n.id)
          .then((_) => Badges.refresh())
          .catchError((_) {});
      setState(() => n.readAt = DateTime.now());
    }
    final mode = n.mode == 'coach' ? UserMode.coach : UserMode.athlete;

    // 영상·피드백 → 영상 화면 바로 열기
    if (n.linkType == 'video' && n.linkId != null) {
      try {
        final v = await VideoService.byId(n.linkId!);
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) =>
              VideoDetailScreen(video: v, isCoach: mode == UserMode.coach),
        ));
      } catch (_) {
        if (mounted) showMessage(context, tr('영상이 삭제됐거나 열 수 없어요.'));
      }
      return;
    }

    // 나머지 → 해당 모드의 탭으로 이동
    final NotificationTarget target;
    if (n.linkType == 'program') {
      target = const NotificationTarget(UserMode.athlete, 1); // 애슬릿 > 프로그램
    } else if (n.linkType == 'nutrition' || (n.linkType == 'perf' && mode == UserMode.athlete)) {
      target = const NotificationTarget(UserMode.athlete, 0); // 애슬릿 > 오늘 운동(체크인 카드)
    } else if (mode == UserMode.coach) {
      target = const NotificationTarget(UserMode.coach, 0); // 코치 > 애슬릿
    } else {
      target = const NotificationTarget(UserMode.athlete, 4); // 애슬릿 > 커뮤니티(내 코치)
    }
    if (mounted) Navigator.of(context).pop(target);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('알림')),
        actions: [
          TextButton(
            onPressed: _markAll,
            child: Text(tr('모두 읽음'),
                style: TextStyle(color: AppColors.neon)),
          ),
          IconButton(
            tooltip: tr('모두 지우기'),
            onPressed: _deleteAll,
            icon: const Icon(Icons.delete_sweep_rounded),
          ),
        ],
      ),
      body: FutureBuilder<List<AppNotification>>(
        future: _future,
        builder: (context, snap) {
          // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const LoadingView();
          }
          if (snap.hasError) {
            return ErrorRetry(error: snap.error!, onRetry: _reload);
          }
          final all = snap.data!;
          final list = _onlyThisMode
              ? all.where((n) => n.mode == widget.mode.name).toList()
              : all;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              MaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: Text(tr('{0} 모드 알림', [widget.mode.korean])),
                          selected: _onlyThisMode,
                          onSelected: (_) =>
                              setState(() => _onlyThisMode = true),
                        ),
                        ChoiceChip(
                          label: Text(tr('전체')),
                          selected: !_onlyThisMode,
                          onSelected: (_) =>
                              setState(() => _onlyThisMode = false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (list.isEmpty)
                      Padding(
                        padding: EdgeInsets.only(top: 60),
                        child: EmptyState(
                          icon: Icons.notifications_none_rounded,
                          title: tr('알림이 없어요'),
                          subtitle: tr('코칭 신청·수락, 새 영상·피드백, 새 프로그램, 결제가 생기면 알려 드려요.'),
                        ),
                      ),
                    for (final n in list)
                      DarkCard(
                        onTap: () => _open(n),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(_icons[n.kind] ?? Icons.notifications_rounded,
                                color: n.isRead
                                    ? AppColors.textMuted
                                    : AppColors.neon),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(trServer(n.title),
                                            style: TextStyle(
                                                fontWeight: n.isRead
                                                    ? FontWeight.w500
                                                    : FontWeight.w800)),
                                      ),
                                      if (!_onlyThisMode)
                                        Text(n.mode == 'coach' ? tr('코치') : tr('애슬릿'),
                                            style: TextStyle(
                                                color: AppColors.textMuted,
                                                fontSize: 12)),
                                    ],
                                  ),
                                  if (n.body.isNotEmpty)
                                    Text(trServer(n.body),
                                        style: TextStyle(
                                            color: n.isRead
                                                ? AppColors.textMuted
                                                : AppColors.white)),
                                  const SizedBox(height: 2),
                                  Text(fmtDateTime(n.createdAt),
                                      style: TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 12)),
                                ],
                              ),
                            ),
                            if (!n.isRead)
                              Container(
                                width: 8,
                                height: 8,
                                margin: const EdgeInsets.only(left: 8, top: 6),
                                decoration: BoxDecoration(
                                    color: AppColors.danger,
                                    shape: BoxShape.circle),
                              ),
                            IconButton(
                              tooltip: tr('알림 삭제'),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _delete(n),
                              icon: Icon(Icons.close,
                                  size: 18, color: AppColors.textMuted),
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
