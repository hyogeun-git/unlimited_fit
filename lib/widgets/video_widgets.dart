import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../screens/video_player_screen.dart';
import '../screens/video_trim_screen.dart';
import '../services/video_service.dart';
import '../theme/app_colors.dart';
import 'neon_widgets.dart';
import '../i18n/i18n.dart';
import '../models/video_analysis.dart';
import 'set_hud.dart';
import 'motion.dart';

/// 카메라 촬영이 되는 기기 (휴대폰 앱 + 휴대폰 브라우저)
/// 웹에서도 defaultTargetPlatform은 접속한 기기(안드로이드/아이폰/PC)를 알려줘요
bool get canUseCamera =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// 앱 안에서 영상 재생이 되는 기기 (휴대폰, 웹). PC는 기본 플레이어로 열기
bool get canPlayInApp =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// 영상 고르기: camera=true면 촬영(최대 60초), false면 갤러리/파일
Future<XFile?> pickVideo({required bool camera}) {
  return ImagePicker().pickVideo(
    source: camera ? ImageSource.camera : ImageSource.gallery,
    maxDuration: const Duration(seconds: 60),
  );
}

/// 고른 영상 + 자를 구간
class PickedVideo {
  const PickedVideo(this.file, [this.trim = VideoTrim.none]);
  final XFile file;
  final VideoTrim trim;
}

/// 영상 열기 (휴대폰: 앱 안 플레이어 / PC: 기본 동영상 앱·브라우저)
Future<void> openVideo(BuildContext context, VideoItem v,
    {String? title, AnalysisData? analysis, SetHudInfo? hud}) async {
  final path = v.storagePath;
  if (path == null || !v.hasVideo) return;
  try {
    final url = await VideoService.playUrl(path);
    if (!context.mounted) return;
    if (canPlayInApp) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          url: url,
          title: title ?? tr('영상'),
          startMs: v.trimStartMs,
          endMs: v.trimEndMs,
          analysis: analysis,
          hud: hud,
        ),
      ));
    } else {
      final ok = await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        showMessage(context, tr('영상을 열지 못했어요.'));
      }
    }
  } catch (e) {
    if (context.mounted) showMessage(context, tr('영상을 불러오지 못했어요: {0}', [e]));
  }
}

/// 📷 촬영 / ⬆ 업로드 버튼 묶음
class VideoPickButtons extends StatelessWidget {
  const VideoPickButtons({
    super.key,
    required this.onPicked,
    this.busy = false,
    this.uploadLabel = '영상 업로드', // i18n-ignore
  });

  /// 영상을 고르고 (가능하면) 앞뒤 자르기까지 끝난 뒤 불림
  final ValueChanged<PickedVideo> onPicked;
  final bool busy;
  final String uploadLabel;

  Future<void> _pick(BuildContext context, bool camera) async {
    try {
      final f = await pickVideo(camera: camera);
      if (f == null || !context.mounted) return;
      // 앱 안에서 재생되는 기기(휴대폰·웹)면 앞뒤 자르기 화면을 거침
      if (!canPlayInApp) {
        onPicked(PickedVideo(f));
        return;
      }
      final trim = await Navigator.of(context).push<VideoTrim>(
        MaterialPageRoute(builder: (_) => VideoTrimScreen(file: f)),
      );
      if (trim == null) return; // 취소
      onPicked(PickedVideo(f, trim));
    } catch (e) {
      if (context.mounted) {
        showMessage(context, tr('영상을 가져오지 못했어요. 카메라·사진 권한을 확인해 주세요.\n{0}', [e]));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
                width: 18,
                height: 18,
                child: InfinityLoader(size: 18)),
            SizedBox(width: 10),
            Text(tr('영상 올리는 중… 화면을 닫지 마세요'),
                style: TextStyle(color: AppColors.textMuted)),
          ],
        ),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (canUseCamera)
          OutlinedButton.icon(
            onPressed: () => _pick(context, true),
            icon: const Icon(Icons.videocam_rounded),
            label: Text(tr('촬영')),
          ),
        OutlinedButton.icon(
          onPressed: () => _pick(context, false),
          icon: const Icon(Icons.upload_rounded),
          label: Text(tr(uploadLabel)),
        ),
      ],
    );
  }
}

/// "11/24 14:30"
String fmtDateTime(DateTime d) =>
    '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
