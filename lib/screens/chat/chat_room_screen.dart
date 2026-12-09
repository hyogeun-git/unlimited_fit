import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/chat_service.dart';
import '../../services/notification_service.dart';
import '../../services/translate_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/chat_media.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import '../../i18n/i18n.dart';
import '../../widgets/video_widgets.dart' show canUseCamera;
import '../../widgets/motion.dart';

/// 1:1 대화방 (실시간)
class ChatRoomScreen extends StatefulWidget {
  const ChatRoomScreen({
    super.key,
    required this.roomId,
    required this.otherName,
    this.otherId,
  });

  final String roomId;
  final String otherName;
  final String? otherId; // 프로필 사진 표시용

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  late final Stream<List<ChatMessage>> _stream =
      ChatService.messages(widget.roomId);
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _sending = false;
  int _lastCount = -1;
  Timer? _readTimer;

  // 나에게서 지운 것 (상대 화면은 그대로)
  DateTime? _clearedAt;
  Set<String> _hidden = {};

  // 번역: 원문으로 보기 / 번역 중인 메시지
  final Set<String> _showOriginal = {};
  final Set<String> _translating = {};

  @override
  void initState() {
    super.initState();
    _markRead();
    _loadState();
  }

  Future<void> _loadState() async {
    try {
      final (cleared, hidden) = await ChatService.roomState(widget.roomId);
      if (mounted) {
        setState(() {
          _clearedAt = cleared;
          _hidden = hidden;
        });
      }
    } catch (_) {
      // 실패해도 대화는 그대로 보여줌
    }
  }

  bool _visible(ChatMessage m) =>
      !_hidden.contains(m.id) &&
      (_clearedAt == null || m.createdAt.isAfter(_clearedAt!));

  /// 메시지 길게 누르기 / 오른쪽 클릭 메뉴
  Future<void> _messageMenu(ChatMessage m, bool mine) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (m.body.trim().isNotEmpty)
              FadeIn(child: ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: Text(tr('복사')),
                onTap: () => Navigator.pop(ctx, 'copy'),
              )),
            FadeIn(child: ListTile(
              leading: const Icon(Icons.visibility_off_rounded),
              title: Text(tr('나에게서 삭제')),
              subtitle: Text(tr('내 화면에서만 사라져요.'),
                  style: TextStyle(color: AppColors.textMuted)),
              onTap: () => Navigator.pop(ctx, 'hide'),
            )),
            if (mine)
              FadeIn(child: ListTile(
                leading: Icon(Icons.delete_outline_rounded,
                    color: AppColors.danger),
                title: Text(tr('모두에게서 삭제'),
                    style: TextStyle(color: AppColors.danger)),
                subtitle: Text(tr('상대방 화면에서도 사라져요.'),
                    style: TextStyle(color: AppColors.textMuted)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              )),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.body));
        if (mounted) showMessage(context, tr('복사했어요.'));
      case 'hide':
        setState(() => _hidden = {..._hidden, m.id});
        try {
          await ChatService.hideMessage(m.id);
        } catch (e) {
          if (mounted) {
            setState(() => _hidden = {..._hidden}..remove(m.id));
            showMessage(context, friendlyError(e));
          }
        }
      case 'delete':
        await _deleteMessage(m);
    }
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('대화 내용 지우기')),
        content: Text(tr('지금까지의 대화를 내 화면에서 모두 지울까요?\n{0}님 화면에는 그대로 남아요.', [widget.otherName])),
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
    try {
      await ChatService.clearRoom(widget.roomId);
      await _loadState();
      Badges.refresh();
      if (mounted) showMessage(context, tr('대화 내용을 지웠어요.'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  void dispose() {
    _readTimer?.cancel();
    _input.dispose();
    _focus.dispose();
    Badges.refresh();
    super.dispose();
  }

  void _markRead() {
    _readTimer?.cancel();
    _readTimer = Timer(const Duration(milliseconds: 500), () {
      ChatService.markRead(widget.roomId)
          .then((_) => Badges.refresh())
          .catchError((_) {});
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await ChatService.send(widget.roomId, text);
      _input.clear();
      _focus.requestFocus();
    } catch (e) {
      if (mounted) showMessage(context, tr('보내지 못했어요: {0}', [e]));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 📎 사진·영상 보내기 (입력창의 글도 같이 보내요)
  Future<void> _attach() async {
    if (_sending) return;
    final cam = canUseCamera;
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeIn(child: ListTile(
              leading: Icon(Icons.photo_library_rounded, color: AppColors.neon),
              title: Text(tr('사진 보내기')),
              onTap: () => Navigator.pop(ctx, 'image'),
            )),
            if (cam)
              FadeIn(child: ListTile(
                leading: Icon(Icons.photo_camera_rounded, color: AppColors.neon),
                title: Text(tr('사진 찍어서 보내기')),
                onTap: () => Navigator.pop(ctx, 'image-cam'),
              )),
            FadeIn(child: ListTile(
              leading: Icon(Icons.video_library_rounded, color: AppColors.neon),
              title: Text(tr('영상 보내기')),
              subtitle: Text(tr('50MB 이하'),
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              onTap: () => Navigator.pop(ctx, 'video'),
            )),
            if (cam)
              FadeIn(child: ListTile(
                leading: Icon(Icons.videocam_rounded, color: AppColors.neon),
                title: Text(tr('영상 찍어서 보내기')),
                subtitle: Text(tr('최대 60초'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                onTap: () => Navigator.pop(ctx, 'video-cam'),
              )),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    final video = pick.startsWith('video');
    final camera = pick.endsWith('-cam');
    try {
      final file = video
          ? await ChatService.pickVideo(camera: camera)
          : await ChatService.pickImage(camera: camera);
      if (file == null || !mounted) return;
      setState(() => _sending = true);
      final caption = _input.text.trim();
      await ChatService.sendMedia(widget.roomId, file, video: video, caption: caption);
      if (caption.isNotEmpty) _input.clear();
    } catch (e) {
      if (mounted) showMessage(context, tr('보내지 못했어요: {0}', [friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteMessage(ChatMessage m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('메시지 삭제')),
        content: Text(tr('"{0}"\n\n이 메시지를 삭제할까요? 상대방 화면에서도 사라져요.', [m.body.trim().isEmpty ? (m.isVideo ? tr('🎬 영상') : tr('📷 사진')) : m.body.length > 40 ? '${m.body.substring(0, 40)}…' : m.body])),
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
      await ChatService.deleteMessage(m.id, mediaPath: m.mediaPath);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  String _time(DateTime d) {
    final h = d.hour;
    final ampm = h < 12 ? tr('오전') : tr('오후');
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$ampm $h12:${d.minute.toString().padLeft(2, '0')}';
  }

  String _dateLabel(DateTime d) {
    final w = [tr('월'), tr('화'), tr('수'), tr('목'), tr('금'), tr('토'), tr('일')];
    return tr('{0}년 {1}월 {2}일 {3}요일', [d.year, d.month, d.day, w[d.weekday - 1]]);
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final me = ChatService.myId;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            NameAvatar(widget.otherName, radius: 16, userId: widget.otherId),
            const SizedBox(width: 10),
            Expanded(
                child: Text(widget.otherName,
                    overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('더보기'),
            onSelected: (v) {
              if (v == 'clear') _clearAll();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'clear',
                child: Text(tr('대화 내용 지우기 (나만)')),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<ChatMessage>>(
              stream: _stream,
              builder: (context, snap) {
                if (snap.hasError) {
                  return Center(
                      child: Text(tr('메시지를 불러오지 못했어요.\n{0}', [snap.error]),
                          textAlign: TextAlign.center));
                }
                if (!snap.hasData) {
                  return const LoadingView();
                }
                final all = snap.data!;
                // 새 메시지가 오면 읽음 표시
                if (all.length != _lastCount) {
                  _lastCount = all.length;
                  _markRead();
                }
                final msgs = all.where(_visible).toList();
                if (msgs.isEmpty) {
                  return EmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: tr('{0}님과의 대화', [widget.otherName]),
                    subtitle: tr('첫 메시지를 보내 보세요.\n메시지를 길게 누르면(PC는 오른쪽 클릭) 복사·삭제할 수 있어요.'),
                  );
                }
                // 최신 메시지가 아래에 오도록 reverse 리스트
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                  itemCount: msgs.length,
                  itemBuilder: (context, i) {
                    final idx = msgs.length - 1 - i;
                    final m = msgs[idx];
                    final mine = m.senderId == me;
                    final prev = idx > 0 ? msgs[idx - 1] : null;
                    final showDate =
                        prev == null || !_sameDay(prev.createdAt, m.createdAt);
                    return MaxWidth(
                      width: 760,
                      child: Column(
                        children: [
                          if (showDate)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(_dateLabel(m.createdAt),
                                  style: TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: 12)),
                            ),
                          _bubble(m, mine),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          // 입력창
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: MaxWidth(
                width: 760,
                child: Row(
                  children: [
                    // 📎 사진·영상
                    IconButton(
                      tooltip: tr('사진·영상 보내기'),
                      onPressed: _sending ? null : _attach,
                      icon: Icon(Icons.add_photo_alternate_rounded,
                          color: AppColors.neon),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: 2000,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        style: const TextStyle(fontSize: 15),
                        // 눈에 보이는 입력 칸 (둥근 테두리, 누르면 하늘색)
                        decoration: InputDecoration(
                          hintText: tr('메시지를 입력하세요'),
                          hintStyle: TextStyle(color: AppColors.textMuted),
                          counterText: '',
                          isDense: true,
                          filled: true,
                          fillColor: AppColors.bg,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 12),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(
                                color: AppColors.textMuted.withValues(alpha: 0.5)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(
                                color: AppColors.neon, width: 1.6),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // 보내기: 동그란 하늘색 버튼
                    SizedBox(
                      width: 46,
                      height: 46,
                      child: IconButton.filled(
                        tooltip: tr('보내기'),
                        onPressed: _sending ? null : _send,
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.neon,
                          foregroundColor: AppColors.onNeon,
                        ),
                        icon: const Icon(Icons.send_rounded, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 번역 보기 ↔ 원문 보기
  Future<void> _toggleTranslate(ChatMessage m) async {
    if (TranslateService.cached(m.id) != null) {
      setState(() {
        if (!_showOriginal.remove(m.id)) _showOriginal.add(m.id);
      });
      return;
    }
    if (_translating.contains(m.id)) return;
    setState(() => _translating.add(m.id));
    try {
      await TranslateService.translate(m.id);
      _showOriginal.remove(m.id);
    } on TranslateException catch (e) {
      if (mounted) {
        showMessage(
            context,
            switch (e.reason) {
              TranslateFail.limit =>
                tr('오늘 번역 횟수를 다 썼어요. 내일 다시 시도해 주세요.'),
              TranslateFail.failed =>
                tr('번역하지 못했어요. 잠시 후 다시 시도해 주세요.'),
              TranslateFail.notReady =>
                tr('메시지 번역 기능은 준비 중이에요. 곧 열릴 거예요!'),
            });
      }
    } finally {
      if (mounted) setState(() => _translating.remove(m.id));
    }
  }

  Widget _translateButton(ChatMessage m) {
    final translated = TranslateService.cached(m.id);
    final busy = _translating.contains(m.id);
    final label = busy
        ? tr('번역 중…')
        : translated != null && !_showOriginal.contains(m.id)
            ? tr('원문 보기')
            : tr('번역 보기');
    return InkWell(
      onTap: busy ? null : () => _toggleTranslate(m),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 3, 6, 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            busy
                ? SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.6, color: AppColors.neon))
                : Icon(Icons.translate_rounded,
                    size: 13, color: AppColors.neon),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    color: AppColors.neon,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _bubble(ChatMessage m, bool mine) {
    // 상대 메시지가 내 언어가 아니면 번역 버튼
    final canTranslate = !mine && TranslateService.needs(m.body);
    final translated = canTranslate ? TranslateService.cached(m.id) : null;
    final showTranslated = translated != null && !_showOriginal.contains(m.id);
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 480),
      padding: m.mediaPath == null
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
          : const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: mine ? AppColors.neon : AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(mine ? 16 : 4),
          bottomRight: Radius.circular(mine ? 4 : 16),
        ),
      ),
      child: m.mediaPath == null
          ? Text(showTranslated ? translated! : m.body,
              style: TextStyle(
                  color: mine ? AppColors.onNeon : AppColors.white, fontSize: 15))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ChatMedia(key: ValueKey(m.mediaPath), message: m),
                if (m.body.trim().isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                    child: Text(showTranslated ? translated! : m.body,
                        style: TextStyle(
                            color: mine ? AppColors.onNeon : AppColors.white,
                            fontSize: 15)),
                  ),
                ],
              ],
            ),
    );
    final time = Text(_time(m.createdAt),
        style: TextStyle(color: AppColors.textMuted, fontSize: 11));
    // 길게 누르기(휴대폰) / 오른쪽 클릭(PC) → 복사·삭제 메뉴
    final gesture = GestureDetector(
      onLongPress: () => _messageMenu(m, mine),
      onSecondaryTap: () => _messageMenu(m, mine),
      child: bubble,
    );
    final tappable = canTranslate
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [gesture, _translateButton(m)],
          )
        : gesture;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment:
            mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: mine
            ? [time, const SizedBox(width: 6), Flexible(child: tappable)]
            : [Flexible(child: tappable), const SizedBox(width: 6), time],
      ),
    );
  }
}
