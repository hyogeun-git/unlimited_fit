import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

/// 웹: 고른 파일의 path가 브라우저 주소(blob:)라서 주소로 열기
VideoPlayerController localVideoController(XFile file) =>
    VideoPlayerController.networkUrl(Uri.parse(file.path));
