import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import 'motion.dart';

/// 앱을 켤 때 한 번 나오는 인트로 애니메이션 (약 2초, 누르면 건너뛰기)
///  1) 어두운 타일이 커지며 등장 → 2) 원판이 양옆에서 들어옴
///  3) 하늘색 ∞ 가 그려짐 → 4) 빛이 한 번 퍼짐 → 5) UNLIMITED FIT 글자
///  뒤에서는 child(로그인/홈)가 미리 준비되고, 끝나면 부드럽게 사라짐
class IntroSplash extends StatefulWidget {
  const IntroSplash({super.key, required this.child});

  final Widget child;

  /// 앱을 켤 때 한 번만 (화면이 다시 그려져도 다시 안 나옴)
  static bool _played = false;

  @override
  State<IntroSplash> createState() => _IntroSplashState();
}

class _IntroSplashState extends State<IntroSplash> with TickerProviderStateMixin {
  static const _bg = Color(0xFF16181D);
  static const _neon = Color(0xFF5AB8F0);
  static const _ink = Color(0xFFF2F5F8);

  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2100));
  late final AnimationController _out =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  bool _done = IntroSplash._played;

  /// 인트로 화면이 완전히 사라졌는지
  late bool _gone = IntroSplash._played;

  @override
  void initState() {
    super.initState();
    if (_done) return;
    IntroSplash._played = true;
    Motion.holdEntries.value = true; // 뒤 화면 박스들은 인트로 끝나고 날아오게
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // '동작 줄이기' 설정이면 짧게
      if (MediaQuery.of(context).disableAnimations) {
        _finish();
        return;
      }
      _c.forward().whenComplete(_finish);
    });
  }

  Future<void> _finish() async {
    if (_done || !mounted) return;
    _done = true;
    // 인트로가 걷히기 시작하면 첫 화면 박스들이 아래에서 차례로 날아옴 (한 번만)
    Motion.cascade(const Offset(0, Motion.flyUp));
    Motion.holdEntries.value = false;
    await _out.forward();
    if (mounted) setState(() => _gone = true);
  }

  @override
  void dispose() {
    if (!_gone) Motion.holdEntries.value = false;
    _c.dispose();
    _out.dispose();
    super.dispose();
  }

  /// 전체 진행(0~1) 중 [a, b] 구간을 0~1 로
  double _seg(double a, double b, [Curve curve = Curves.easeOutCubic]) {
    final t = ((_c.value - a) / (b - a)).clamp(0.0, 1.0);
    return curve.transform(t);
  }

  @override
  Widget build(BuildContext context) {
    // 뒤 화면(child)은 항상 같은 자리에 두기: 인트로가 끝나도 다시 만들어지지 않음
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!_gone)
        AnimatedBuilder(
          animation: Listenable.merge([_c, _out]),
          builder: (context, _) {
            final out = Curves.easeInCubic.transform(_out.value);
            return IgnorePointer(
              ignoring: _out.value > 0.5,
              child: Opacity(
                opacity: 1 - out,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _finish, // 누르면 건너뛰기
                  child: Material(
                    color: _bg,
                    child: Transform.scale(scale: 1 + out * 0.06, child: _content()),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _content() {
    final tile = _seg(0.0, 0.28, Curves.easeOutBack);
    final plates = _seg(0.12, 0.42);
    final draw = _seg(0.32, 0.68, Curves.easeInOutCubic);
    final glow = _seg(0.62, 0.78) - _seg(0.80, 1.0) * 0.6;
    final word = _seg(0.55, 0.85);
    final tag = _seg(0.75, 0.95);
    const size = 112.0;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(
            opacity: tile.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: 0.6 + 0.4 * tile,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(size * 0.23),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF252932), _bg],
                  ),
                  border: Border.all(color: const Color(0x1AFFFFFF)),
                  boxShadow: [
                    BoxShadow(
                      color: _neon.withValues(alpha: 0.12 + 0.35 * glow.clamp(0.0, 1.0)),
                      blurRadius: 24 + 40 * glow.clamp(0.0, 1.0),
                      spreadRadius: -6 + 6 * glow.clamp(0.0, 1.0),
                    ),
                  ],
                ),
                child: CustomPaint(
                  painter: _IntroMarkPainter(plates: plates, draw: draw, glow: glow.clamp(0.0, 1.0)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 26),
          _letters(word),
          const SizedBox(height: 10),
          Opacity(
            opacity: tag,
            child: Transform.translate(
              offset: Offset(0, 6 * (1 - tag)),
              child: const Text(
                'COACHING  ·  TRAINING  ·  GROWTH',
                style: TextStyle(
                  color: Color(0xFF8A96A3),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.5,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// UNLIMITED FIT 글자가 한 글자씩 떠오름
  Widget _letters(double p) {
    const text = 'UNLIMITED FIT';
    final chars = text.split('');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < chars.length; i++)
          Builder(builder: (_) {
            final start = i / chars.length * 0.6;
            final t = Curves.easeOutCubic.transform(((p - start) / 0.4).clamp(0.0, 1.0));
            return Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, 10 * (1 - t)),
                child: Text(
                  chars[i] == ' ' ? ' ' : chars[i],
                  style: TextStyle(
                    color: i >= 10 ? _neon : _ink,
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }
}

/// ∞ 덤벨: 원판은 양옆에서 들어오고, ∞ 는 선이 그려지듯
class _IntroMarkPainter extends CustomPainter {
  _IntroMarkPainter({required this.plates, required this.draw, required this.glow});

  final double plates;
  final double draw;
  final double glow;

  static const _neon = Color(0xFF5AB8F0);
  static const _ink = Color(0xFFF2F5F8);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    canvas.save();
    canvas.scale(s);
    final fill = Paint()..color = _ink.withValues(alpha: plates);
    final dx = 18 * (1 - plates);
    RRect r(double x, double y, double w, double h, double rad) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(rad));
    canvas.drawRRect(r(13 - dx, 31, 12, 38, 4), fill);
    canvas.drawRRect(r(25 - dx, 37, 7, 26, 3), fill);
    canvas.drawRRect(r(75 + dx, 31, 12, 38, 4), fill);
    canvas.drawRRect(r(68 + dx, 37, 7, 26, 3), fill);

    if (draw > 0) {
      final inf = Path()
        ..moveTo(50, 50)
        ..cubicTo(46, 43, 40, 40.5, 36, 43.5)
        ..cubicTo(32.5, 46.5, 32.5, 53.5, 36, 56.5)
        ..cubicTo(40, 59.5, 46, 57, 50, 50)
        ..cubicTo(54, 43, 60, 40.5, 64, 43.5)
        ..cubicTo(67.5, 46.5, 67.5, 53.5, 64, 56.5)
        ..cubicTo(60, 59.5, 54, 57, 50, 50);
      // 그려진 만큼만 잘라내기
      final drawn = Path();
      for (final PathMetric m in inf.computeMetrics()) {
        drawn.addPath(m.extractPath(0, m.length * draw), Offset.zero);
      }
      if (glow > 0) {
        canvas.drawPath(
          drawn,
          Paint()
            ..color = _neon.withValues(alpha: 0.45 * glow)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 12
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
      }
      canvas.drawPath(
        drawn,
        Paint()
          ..color = _neon
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_IntroMarkPainter old) =>
      old.plates != plates || old.draw != draw || old.glow != glow;
}
