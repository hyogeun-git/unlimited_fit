import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 지금 돌아가는 휴식 타이머
class RestState {
  RestState({required this.endsAt, required this.totalSec, required this.label});

  final DateTime endsAt;
  final int totalSec;

  /// 예) "스쿼트 2세트 완료"
  final String label;

  int get leftSec {
    final ms = endsAt.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  RestState copyWith({DateTime? endsAt, int? totalSec}) => RestState(
      endsAt: endsAt ?? this.endsAt,
      totalSec: totalSec ?? this.totalSec,
      label: label);
}

/// 휴식 타이머 (앱 전체에 하나)
/// 세트 ✓ → 프로그램의 휴식 시간(없으면 기본값)으로 자동 시작
class RestTimer {
  static final ValueNotifier<RestState?> state = ValueNotifier(null);

  /// 세트 완료하면 자동으로 시작할지
  static final ValueNotifier<bool> auto = ValueNotifier(true);

  /// 휴식 시간이 안 적힌 종목의 기본 휴식 (초)
  static int defaultSec = 90;

  static const _autoKey = 'rest_auto';
  static const _defaultKey = 'rest_default_sec';

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      auto.value = p.getBool(_autoKey) ?? true;
      defaultSec = p.getInt(_defaultKey) ?? 90;
    } catch (_) {}
  }

  static Future<void> setAuto(bool v) async {
    auto.value = v;
    if (!v) stop();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_autoKey, v);
    } catch (_) {}
  }

  static Future<void> setDefault(int sec) async {
    defaultSec = sec.clamp(10, 900);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_defaultKey, defaultSec);
    } catch (_) {}
  }

  /// 세트 완료 시 호출 (자동 시작이 꺼져 있으면 무시)
  static void onSetDone(int? restSec, String label) {
    if (!auto.value) return;
    start(restSec ?? defaultSec, label);
  }

  static void start(int sec, String label) {
    final s = sec.clamp(5, 900);
    state.value = RestState(
        endsAt: DateTime.now().add(Duration(seconds: s)), totalSec: s, label: label);
  }

  /// 시간 늘리기/줄이기 (초)
  static void add(int sec) {
    final cur = state.value;
    if (cur == null) return;
    final ends = cur.endsAt.add(Duration(seconds: sec));
    if (ends.isBefore(DateTime.now())) {
      stop();
      return;
    }
    state.value = cur.copyWith(
        endsAt: ends, totalSec: (cur.totalSec + sec).clamp(1, 3600));
  }

  static void stop() => state.value = null;
}
