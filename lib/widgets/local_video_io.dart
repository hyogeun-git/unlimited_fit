import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

/// 휴대폰 앱: 파일 경로로 열기
VideoPlayerController localVideoController(XFile file) =>
    VideoPlayerController.file(File(file.path));
