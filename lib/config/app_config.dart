/// 앱 전체 설정
class AppConfig {
  /// 버전 (베타 의견에 같이 저장돼요)
  static const String version = '0.27.2-beta';

  /// 베타 기간 여부 (로그인 화면 BETA 표시, 의견 보내기)
  static const bool isBeta = true;

  /// 앱 안 결제 켜기/끄기
  /// false: 결제 버튼·결제 상태를 숨기고 요금제 가격은 안내용으로만 표시
  /// (PG사 연결 후 true로 바꾸면 결제 기능이 다시 나타나요)
  static const bool paymentsEnabled = false;

  /// 운동 영상 보관 기간 (일). 지나면 영상·분석 좌표 파일만 자동 정리
  /// (SQL video_retention_days() 와 같은 값이어야 해요)
  static const int videoRetentionDays = 90;
}
