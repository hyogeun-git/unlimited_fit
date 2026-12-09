import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/i18n.dart';
import '../screens/video_player_screen.dart';
import '../services/chat_service.dart';
import '../theme/app_colors.dart';
import 'video_widgets.dart' show canPlayInApp;
import 'motion.dart';

/// 메시지 안의 사진·영상
class ChatMedia extends StatefulWidget {
  const ChatMedia({super.key, required this.message});

  final ChatMessage message;

  @override
  State<ChatMedia> createState() => _ChatMediaState();
}

class _ChatMediaState extends State<ChatMedia> {
  late Future<String> _url = ChatService.mediaUrl(widget.message.mediaPath!);

  ChatMessage get m => widget.message;

  Future<void> _open(String url) async {
    if (m.isImage) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _ImageViewer(url: url),
      ));
      return;
    }
    if (canPlayInApp) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(url: url, title: tr('영상')),
      ));
    } else {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _url,
      builder: (context, snap) {
        if (snap.hasError) {
          return _box(
            child: InkWell(
              onTap: () => setState(() => _url = ChatService.mediaUrl(m.mediaPath!)),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.broken_image_outlined, color: AppColors.textMuted),
                  const SizedBox(height: 4),
                  Text(tr('불러오지 못했어요 · 다시 시도'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ],
              ),
            ),
          );
        }
        if (!snap.hasData) {
          return _box(
              child: const Center(
                  child: SizedBox(
                      width: 22,
                      height: 22,
                      child: InfinityLoader(size: 22))));
        }
        final url = snap.data!;
        if (m.isImage) {
          return GestureDetector(
            onTap: () => _open(url),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260, maxHeight: 320),
                child: Image.network(
                  url,
                  fit: BoxFit.cover,
                  loadingBuilder: (_, child, p) =>
                      p == null ? child : _box(child: const Center(child: InfinityLoader(size: 22))),
                  errorBuilder: (_, __, ___) =>
                      _box(child: Icon(Icons.broken_image_outlined, color: AppColors.textMuted)),
                ),
              ),
            ),
          );
        }
        // 영상: 재생 버튼 카드 (눌러서 재생)
        return GestureDetector(
          onTap: () => _open(url),
          child: _box(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(Icons.movie_rounded, size: 64, color: AppColors.line),
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(color: AppColors.neon, shape: BoxShape.circle),
                  child: Icon(Icons.play_arrow_rounded, color: AppColors.onNeon, size: 34),
                ),
                Positioned(
                  left: 10,
                  bottom: 8,
                  child: Text(tr('영상 · 눌러서 재생'),
                      style: TextStyle(color: AppColors.textSub, fontSize: 12)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _box({required Widget child}) => Container(
        width: 240,
        height: 160,
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(12),
        ),
        child: child,
      );
}

/// 사진 크게 보기 (두 손가락으로 확대)
class _ImageViewer extends StatelessWidget {
  const _ImageViewer({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Image.network(url, fit: BoxFit.contain),
        ),
      ),
    );
  }
}
