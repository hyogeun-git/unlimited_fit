import 'package:flutter/material.dart';

import '../../models/coaching.dart';
import '../../services/chat_service.dart';
import '../../services/coaching_service.dart';
import '../../services/notification_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import 'chat_room_screen.dart';
import '../../i18n/i18n.dart';
import '../../widgets/motion.dart';

/// 대화방 열기 (어디서든 사용)
Future<void> openChatWith(
    BuildContext context, String otherId, String otherName) async {
  try {
    final roomId = await ChatService.openRoom(otherId);
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatRoomScreen(roomId: roomId, otherName: otherName, otherId: otherId),
    ));
  } catch (e) {
    if (context.mounted) {
      final msg = e.toString();
      showMessage(
          context,
          msg.contains('메시지를 보낼 수') // i18n-ignore
              ? tr('코칭 관계가 있거나 코치로 활동 중인 사람에게만 메시지를 보낼 수 있어요.')
              : tr('대화방을 열지 못했어요: {0}', [e]));
    }
  }
}

/// 메시지 탭: 대화방 목록
class ChatListTab extends StatefulWidget {
  const ChatListTab({super.key, required this.isCoach});

  final bool isCoach;

  @override
  State<ChatListTab> createState() => _ChatListTabState();
}

class _ChatListTabState extends State<ChatListTab> {
  late Future<List<ChatRoomInfo>> _future = ChatService.myRooms();

  Future<void> _reload() async {
    setState(() => _future = ChatService.myRooms());
    await _future;
    Badges.refresh();
  }

  Future<void> _open(ChatRoomInfo r) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          ChatRoomScreen(roomId: r.roomId, otherName: r.otherName, otherId: r.otherId),
    ));
    _reload();
  }

  Future<void> _hide(ChatRoomInfo r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('대화방 숨기기')),
        content: Text(tr('{0}님과의 대화방을 목록에서 숨길까요?\n대화 내용은 지워지지 않고, 새 메시지가 오면 다시 나타나요.', [r.otherName])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('숨기기'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ChatService.hideRoom(r.roomId);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 새 대화: 코칭 관계에 있는 사람 고르기
  Future<void> _newChat() async {
    List<CoachingLink> links;
    try {
      links = widget.isCoach
          ? (await CoachingService.myLinksAsCoach())
              .where((l) => !l.isSelf)
              .toList()
          : (await CoachingService.myLinksAsAthlete())
              .where((l) => l.isPending || l.isActive)
              .toList();
    } catch (e) {
      if (mounted) showMessage(context, tr('목록을 불러오지 못했어요: {0}', [e]));
      return;
    }
    if (!mounted) return;
    if (links.isEmpty) {
      showMessage(
          context,
          widget.isCoach
              ? tr('코칭 중인 애슬릿이 없어요.')
              : tr('코치가 없어요. 커뮤니티 탭에서 코치 프로필의 "메시지"로 문의할 수 있어요.'));
      return;
    }
    final picked = await showDialog<CoachingLink>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('누구와 대화할까요?')),
        children: [
          for (final l in links)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, l),
              child: Row(children: [
                NameAvatar(widget.isCoach ? l.athleteName : l.coachName,
                    radius: 16,
                    userId: widget.isCoach ? l.athleteId : l.coachId),
                const SizedBox(width: 12),
                Text(widget.isCoach ? l.athleteName : tr('{0} 코치', [l.coachName])),
              ]),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await openChatWith(
        context,
        widget.isCoach ? picked.athleteId : picked.coachId,
        widget.isCoach ? picked.athleteName : picked.coachName);
    _reload();
  }

  String _when(DateTime? d) {
    if (d == null) return '';
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }
    return '${d.month}/${d.day}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        heroTag: 'new-chat-fab',
        onPressed: _newChat,
        backgroundColor: AppColors.neon,
        foregroundColor: AppColors.onNeon,
        tooltip: tr('새 대화'),
        child: const Icon(Icons.edit_rounded),
      ),
      body: FutureBuilder<List<ChatRoomInfo>>(
        future: _future,
        builder: (context, snap) {
          // 새로고침 중에는 이전 화면을 그대로 두고, 처음 불러올 때만 로딩 표시
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const LoadingView();
          }
          if (snap.hasError) {
            return ErrorRetry(error: snap.error!, onRetry: _reload);
          }
          final rooms = snap.data!;
          if (rooms.isEmpty) {
            return RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                children: [
                  const SizedBox(height: 80),
                  EmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: tr('아직 대화가 없어요'),
                    subtitle: widget.isCoach
                        ? tr('오른쪽 아래 버튼으로 애슬릿에게 메시지를 보내 보세요.')
                        : tr('오른쪽 아래 버튼으로 코치에게 메시지를 보내거나,\n커뮤니티에서 코치에게 문의할 수 있어요.'),
                  ),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                MaxWidth(
                  child: Column(
                    children: [
                      for (final r in rooms)
                        DarkCard(
                          onTap: () => _open(r),
                          child: Row(
                            children: [
                              NameAvatar(r.otherName, userId: r.otherId),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(r.otherName,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 16)),
                                    Text(
                                      r.lastMessage.isEmpty
                                          ? tr('대화를 시작해 보세요')
                                          : trServer(r.lastMessage),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: r.unread > 0
                                            ? AppColors.white
                                            : AppColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              PopupMenuButton<String>(
                                tooltip: tr('더보기'),
                                onSelected: (_) => _hide(r),
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                      value: 'hide', child: Text(tr('대화방 숨기기'))),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(_when(r.lastMessageAt),
                                      style: TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 12)),
                                  const SizedBox(height: 4),
                                  if (r.unread > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppColors.danger,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text('${r.unread}',
                                          style: TextStyle(
                                              color: AppColors.white,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800)),
                                    ),
                                ],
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
      ),
    );
  }
}
