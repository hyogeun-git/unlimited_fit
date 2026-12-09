import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/program.dart' show fmtNum, roundToPlate;

/// 무게 단위 (kg / lb). DB에는 항상 kg로 저장하고, 화면에서만 바꿔 보여줘요.
class Units {
  static const _key = 'weight_unit';
  static const kgPerLb = 0.45359237;

  /// true면 lb
  static final ValueNotifier<bool> lb = ValueNotifier(false);

  static bool get isLb => lb.value;

  /// 화면 단위 글자: "kg" / "lb"
  static String get w => isLb ? 'lb' : 'kg';

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      lb.value = p.getString(_key) == 'lb';
    } catch (_) {}
  }

  static Future<void> set(bool useLb) async {
    lb.value = useLb;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, useLb ? 'lb' : 'kg');
    } catch (_) {}
  }

  /// kg → 화면 값 (lb면 0.5 단위로 반올림, 운동 무게용)
  static double? disp(double? kg) {
    if (kg == null) return null;
    if (!isLb) return kg;
    return (kg / kgPerLb * 2).round() / 2;
  }

  /// kg → 화면 값 (lb면 0.1 단위, 체중용)
  static double? dispBody(double? kg) {
    if (kg == null) return null;
    if (!isLb) return kg;
    return (kg / kgPerLb * 10).round() / 10;
  }

  /// 화면에 적은 값 → kg (저장용)
  static double? toKg(double? v) {
    if (v == null) return null;
    if (!isLb) return v;
    return (v * kgPerLb * 1000).round() / 1000;
  }

  /// 무게 차이(증량 등) 화면 값 → kg
  static double deltaToKg(double v) => isLb ? v * kgPerLb : v;

  /// 원판 단위 반올림 (kg: 2.5kg / lb: 5lb), 결과는 kg
  static double plate(double kg) {
    if (!isLb) return roundToPlate(kg);
    final lbs = (kg / kgPerLb / 5).round() * 5;
    return lbs * kgPerLb;
  }

  /// 원판 계산 단위 설명: "2.5kg" / "5lb"
  static String get plateStep => isLb ? '5lb' : '2.5kg';
}

/// 운동 무게 표시: 100 → "100kg" / "220.5lb"
String fmtW(double? kg, {bool unit = true}) {
  final v = Units.disp(kg);
  if (v == null) return '';
  return unit ? '${fmtNum(v)}${Units.w}' : fmtNum(v);
}

/// 체중 표시
String fmtBody(double? kg, {bool unit = true}) {
  final v = Units.dispBody(kg);
  if (v == null) return '';
  return unit ? '${fmtNum(v)}${Units.w}' : fmtNum(v);
}

/// 입력칸에 넣을 글자 (운동 무게)
String wText(double? kg) => kg == null ? '' : fmtNum(Units.disp(kg));
