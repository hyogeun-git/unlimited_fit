// 내 기기에서 고른 영상을 미리보기용 플레이어로 열기
// 웹은 브라우저 주소(blob:)로, 휴대폰 앱은 파일 경로로 열어야 해서 나눠 둠
export 'local_video_web.dart' if (dart.library.io) 'local_video_io.dart';
