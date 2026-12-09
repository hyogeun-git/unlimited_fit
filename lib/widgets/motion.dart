import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'brand_mark.dart';

/// 앱 전체 움직임 규칙 (한 곳에서 조절)
class Motion {
  static const fast = Duration(milliseconds: 180);
  static const normal = Duration(milliseconds: 280);
  static const slow = Duration(milliseconds: 420);
  static const curve = Curves.easeOutCubic;

  /// 박스가 날아오는 거리 (px): 화면 이동은 아래에서, 탭 전환은 옆에서
  static const flyUp = 140.0;
  static const flySide = 220.0;

  /// 박스 하나가 날아오는 시간 / 박스 사이 간격
  static const boxDuration = Duration(milliseconds: 520);
  static const boxGap = Duration(milliseconds: 60);

  /// 박스(카드)가 들어오는 방향: 화면 이동 = 아래에서, 탭 전환 = 탭 방향 옆에서
  static Offset _entry = const Offset(0, flyUp);
  static DateTime _cascadeUntil = DateTime(2000);

  /// 화면·탭이 바뀔 때 호출: 이후 1.2초 동안 나타나는 박스들이 이 방향에서 차례로 채워짐
  ///  (데이터를 불러온 뒤 나타나는 박스도 포함)
  static void cascade(Offset from) {
    _entry = from;
    _cascadeUntil = DateTime.now().add(const Duration(milliseconds: 1200));
    _count = 0;
  }

  static bool get _inCascade => DateTime.now().isBefore(_cascadeUntil);

  /// 인트로가 덮고 있는 동안은 박스들이 기다렸다가, 인트로가 걷히면 그때 날아옴
  static final ValueNotifier<bool> holdEntries = ValueNotifier(false);

  /// 지금 나타나는 박스의 시작 위치 (스크롤로 나타날 땐 아래에서 살짝만)
  static Offset get entry => _inCascade ? _entry : const Offset(0, 10);

  /// 한 번에 나타나는 박스들을 순서대로 (0.05초 간격, 스크롤 중엔 바로)
  static DateTime _last = DateTime(2000);
  static int _count = 0;
  static Duration nextStagger() {
    if (!_inCascade) return Duration.zero;
    final now = DateTime.now();
    if (now.difference(_last) > const Duration(milliseconds: 300)) _count = 0;
    _last = now;
    final d = boxGap * _count.clamp(0, 10);
    _count++;
    return d;
  }
}

/// 화면 이동: 살짝 아래에서 떠오르며 나타나고, 뒤 화면은 살짝 물러남
class SmoothPageTransitionsBuilder extends PageTransitionsBuilder {
  const SmoothPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Motion.normal;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final inCurve = CurvedAnimation(parent: animation, curve: Motion.curve, reverseCurve: Curves.easeInCubic);
    final outCurve = CurvedAnimation(parent: secondaryAnimation, curve: Motion.curve);
    // 새 화면: 투명 → 보임, 아래 3% → 제자리, 98% → 100%
    final entering = FadeTransition(
      opacity: inCurve,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(inCurve),
        child: ScaleTransition(
          scale: Tween(begin: 0.98, end: 1.0).animate(inCurve),
          child: child,
        ),
      ),
    );
    // 뒤 화면: 살짝 작아지고 어두워짐
    return ScaleTransition(
      scale: Tween(begin: 1.0, end: 0.97).animate(outCurve),
      child: FadeTransition(
        opacity: Tween(begin: 1.0, end: 0.6).animate(outCurve),
        child: entering,
      ),
    );
  }
}

/// 모든 플랫폼에 같은 화면 이동 효과
///  · CascadePageTransitionsBuilder: 화면은 빠르게 깔리고 박스들이 아래에서 순서대로 채워짐 (기본)
///  · RevealPageTransitionsBuilder: 누른 자리에서 원이 퍼지며 열림
///  · SmoothPageTransitionsBuilder: 화면 전체가 아래에서 살짝 떠오름
const appPageTransitions = PageTransitionsTheme(builders: {
  TargetPlatform.android: CascadePageTransitionsBuilder(),
  TargetPlatform.iOS: CascadePageTransitionsBuilder(),
  TargetPlatform.macOS: CascadePageTransitionsBuilder(),
  TargetPlatform.windows: CascadePageTransitionsBuilder(),
  TargetPlatform.linux: CascadePageTransitionsBuilder(),
  TargetPlatform.fuchsia: CascadePageTransitionsBuilder(),
});

/// 화면 이동: 새 화면 바탕은 0.2초 안에 깔리고, 그 위 박스(카드)들이 아래에서 차례로 올라와 채워짐
///  뒤로 갈 때는 화면이 아래로 살짝 내려가며 사라짐
class CascadePageTransitionsBuilder extends PageTransitionsBuilder {
  const CascadePageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 320);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (animation.status == AnimationStatus.forward && animation.value < 0.05) {
      Motion.cascade(const Offset(0, Motion.flyUp)); // 새 화면 박스는 아래에서 날아옴
    }
    final bg = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 0.6, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );
    final outCurve = CurvedAnimation(parent: secondaryAnimation, curve: Motion.curve);
    return FadeTransition(
      opacity: Tween(begin: 1.0, end: 0.5).animate(outCurve),
      child: SlideTransition(
        position: Tween(begin: Offset.zero, end: const Offset(-0.04, 0)).animate(outCurve),
        child: FadeTransition(
          opacity: bg,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(bg),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 하단 탭 전환: 오른쪽 탭으로 가면 오른쪽에서, 왼쪽 탭이면 왼쪽에서 스르륵
class TabSwitcher extends StatefulWidget {
  const TabSwitcher({super.key, required this.index, required this.child});

  /// 지금 탭 번호 (방향 계산용)
  final int index;

  /// 지금 탭 화면 (key 가 바뀌면 전환 애니메이션)
  final Widget child;

  @override
  State<TabSwitcher> createState() => _TabSwitcherState();
}

class _TabSwitcherState extends State<TabSwitcher> {
  int _dir = 0; // 1: 오른쪽으로 이동, -1: 왼쪽

  @override
  void didUpdateWidget(TabSwitcher old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      _dir = widget.index > old.index ? 1 : -1;
      Motion.cascade(Offset(Motion.flySide * _dir, 0)); // 새 탭 박스들은 옆에서 날아옴
    } else if (old.child.key != widget.child.key) {
      // 같은 탭을 다시 눌러 새로고침했을 때만 (알림 배지 갱신 등으로 다시 그릴 땐 아무것도 안 함)
      _dir = 0;
      Motion.cascade(const Offset(0, Motion.flyUp));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Motion.normal,
      reverseDuration: Motion.fast,
      switchInCurve: Motion.curve,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand, // 원래 화면처럼 꽉 채우기
        children: [...previous, if (current != null) current],
      ),
      transitionBuilder: (child, anim) {
        final isIncoming = child.key == widget.child.key;
        final dx = 0.02 * _dir * (isIncoming ? 1 : -1);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(anim),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// 처음 그려질 때 살짝 떠오르며 나타나기 (목록 항목은 delay 로 순서대로)
class FadeIn extends StatefulWidget {
  const FadeIn({super.key, required this.child, this.delay, this.offset});

  final Widget child;

  /// 안 정하면 같이 나타나는 박스끼리 자동으로 순서대로
  final Duration? delay;

  /// 들어오는 방향·거리 (안 정하면 Motion.entry)
  final Offset? offset;

  /// 목록 n번째 항목용 딜레이 (최대 8개까지만 늘어남)
  static Duration stagger(int i) => Duration(milliseconds: 40 * (i.clamp(0, 8)));

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.boxDuration);
  // 멀리서 빠르게 날아와 살짝 지나쳤다가 제자리 (부드러운 오버슈트)
  late final Animation<double> _move = CurvedAnimation(parent: _c, curve: const _SoftBack());
  late final Animation<double> _fade =
      CurvedAnimation(parent: _c, curve: const Interval(0, 0.45, curve: Curves.easeOut));
  late final Offset _from = widget.offset ?? Motion.entry;

  /// 이미 움직이는 박스 안에 있으면 따로 안 움직임
  bool _nested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nested = context.getInheritedWidgetOfExactType<_FadeInScope>() != null;
    if (nested && !_nested && !_c.isAnimating) _c.value = 1;
    _nested = nested;
  }

  @override
  void initState() {
    super.initState();
    // 바깥 박스 확인은 첫 프레임 뒤 (didChangeDependencies 에서)
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  void _start() {
    if (!mounted || _nested) return;
    if (Motion.holdEntries.value) {
      // 인트로 끝날 때까지 기다리기
      void go() {
        if (Motion.holdEntries.value) return;
        Motion.holdEntries.removeListener(go);
        _start();
      }
      Motion.holdEntries.addListener(go);
      return;
    }
    final delay = widget.delay ?? Motion.nextStagger();
    if (delay == Duration.zero) {
      _c.forward();
    } else {
      Future.delayed(delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 구조는 항상 같게: 중첩이면 움직임만 0 (값 1 고정)
    return _FadeInScope(
      child: AnimatedBuilder(
      animation: _c,
      builder: (_, child) => Opacity(
        opacity: _fade.value,
        child: Transform.translate(
          offset: _from * (1 - _move.value),
          child: Transform.scale(scale: 0.96 + 0.04 * _fade.value, child: child),
        ),
      ),
      child: widget.child,
      ),
    );
  }
}

class _FadeInScope extends InheritedWidget {
  const _FadeInScope({required super.child});

  @override
  bool updateShouldNotify(_FadeInScope old) => false;
}

/// 불러오는 중: 빙글빙글 대신 반짝이는 카드 모양 자리 (짧은 로딩이면 안 보이게 0.15초 뒤 등장)
class LoadingView extends StatefulWidget {
  const LoadingView({super.key, this.rows = 4});

  final int rows;

  @override
  State<LoadingView> createState() => _LoadingViewState();
}

class _LoadingViewState extends State<LoadingView> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();
  bool _show = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _bar(double w, double h) => Container(
        width: w,
        height: h,
        decoration: BoxDecoration(color: AppColors.line2, borderRadius: BorderRadius.circular(6)),
      );

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _show ? 1 : 0,
      duration: Motion.normal,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          // 왼쪽 → 오른쪽으로 지나가는 빛
          final t = _c.value * 3 - 1;
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (r) => LinearGradient(
              begin: Alignment(t - 0.6, 0),
              end: Alignment(t + 0.6, 0),
              colors: [
                Colors.transparent,
                AppColors.white.withValues(alpha: AppTheme.isLight ? 0.35 : 0.08),
                Colors.transparent,
              ],
            ).createShader(r),
            child: child,
          );
        },
        child: LayoutBuilder(builder: (context, box) {
          // 높이가 정해진 곳이면 들어가는 만큼만 (넘침 방지)
          final n = box.hasBoundedHeight
              ? ((box.maxHeight - 32) ~/ 86).clamp(1, widget.rows)
              : widget.rows;
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [for (var i = 0; i < n; i++) _row(i)],
            ),
          );
        }),
      ),
    );
  }

  Widget _row(int i) => Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: AppColors.line2, shape: BoxShape.circle),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _bar(i.isEven ? 160 : 120, 14),
                      const SizedBox(height: 8),
                      _bar(i.isEven ? 90 : 140, 11),
                    ],
                  ),
                ),
              ],
            ),
          );
}

/// 앱 시작 로딩: 로고가 천천히 숨 쉬듯
class BrandLoading extends StatefulWidget {
  const BrandLoading({super.key});

  @override
  State<BrandLoading> createState() => _BrandLoadingState();
}

class _BrandLoadingState extends State<BrandLoading> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final v = Curves.easeInOut.transform(_c.value);
          return Opacity(
            opacity: 0.65 + 0.35 * v,
            child: Transform.scale(scale: 0.96 + 0.04 * v, child: child),
          );
        },
        child: const BrandMark(size: 84),
      ),
    );
  }
}

/// 누르면 살짝 눌리는 카드·버튼 (onTap 있을 때만)
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool v) {
    if (widget.enabled && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? 0.98 : 1,
        duration: Motion.fast,
        curve: Motion.curve,
        child: widget.child,
      ),
    );
  }
}

// ───────────────────────── 브랜드 전환 효과 (인트로와 같은 느낌) ─────────────────────────

/// 마지막으로 누른 위치 (화면이 그 자리에서 열리도록)
class TapTracker {
  static Offset? last;
}

/// 앱 전체에서 누른 위치 기억 (MaterialApp.builder 에서 감싸기)
class TapTrackerScope extends StatelessWidget {
  const TapTrackerScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => TapTracker.last = e.position,
        child: child,
      );
}

/// ∞ 손잡이와 같은 곡선 (100 x 100 기준)
Path infinityPath() => Path()
  ..moveTo(50, 50)
  ..cubicTo(46, 43, 40, 40.5, 36, 43.5)
  ..cubicTo(32.5, 46.5, 32.5, 53.5, 36, 56.5)
  ..cubicTo(40, 59.5, 46, 57, 50, 50)
  ..cubicTo(54, 43, 60, 40.5, 64, 43.5)
  ..cubicTo(67.5, 46.5, 67.5, 53.5, 64, 56.5)
  ..cubicTo(60, 59.5, 54, 57, 50, 50);

/// 화면 이동: 누른 자리에서 원이 퍼지며 새 화면이 열리고, 가장자리에 하늘색 빛이 스침
///  뒤로 가면 그 자리로 다시 모여서 닫혀요
class RevealPageTransitionsBuilder extends PageTransitionsBuilder {
  const RevealPageTransitionsBuilder();

  static final Expando<Offset> _origin = Expando<Offset>('reveal-origin');

  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 이 화면을 연 순간의 터치 위치 (없으면 화면 가운데)
    final size = MediaQuery.sizeOf(context);
    final origin = _origin[route] ??= TapTracker.last ?? Offset(size.width / 2, size.height / 2);
    final outCurve = CurvedAnimation(parent: secondaryAnimation, curve: Motion.curve);
    return ScaleTransition(
      scale: Tween(begin: 1.0, end: 0.97).animate(outCurve),
      child: FadeTransition(
        opacity: Tween(begin: 1.0, end: 0.6).animate(outCurve),
        child: _Reveal(animation: animation, origin: origin, child: child),
      ),
    );
  }
}

class _Reveal extends StatelessWidget {
  const _Reveal({required this.animation, required this.origin, required this.child});

  final Animation<double> animation;
  final Offset origin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        // 다 열렸으면 잘라내기 없이 (구조는 그대로 두어 화면이 다시 만들어지지 않게)
        final done = animation.status == AnimationStatus.completed;
        final t = (animation.status == AnimationStatus.reverse ? Curves.easeInCubic : Curves.easeOutCubic)
            .transform(animation.value);
        final size = MediaQuery.sizeOf(context);
        // 터치 위치에서 가장 먼 모서리까지
        double far(double x, double y) => (Offset(x, y) - origin).distance;
        final maxR = [far(0, 0), far(size.width, 0), far(0, size.height), far(size.width, size.height)]
            .reduce((a, b) => a > b ? a : b);
        final r = maxR * t;
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipPath(
              clipper: done ? null : _CircleClipper(origin, r),
              child: Opacity(opacity: done ? 1 : (t * 2).clamp(0.0, 1.0), child: child),
            ),
            IgnorePointer(
              child: CustomPaint(painter: _RingPainter(origin, r, done ? 0 : 1 - t)),
            ),
          ],
        );
      },
    );
  }
}

class _CircleClipper extends CustomClipper<Path> {
  _CircleClipper(this.c, this.r);
  final Offset c;
  final double r;

  @override
  Path getClip(Size size) => Path()..addOval(Rect.fromCircle(center: c, radius: r));

  @override
  bool shouldReclip(_CircleClipper old) => old.c != c || old.r != r;
}

/// 퍼지는 원의 가장자리 빛
class _RingPainter extends CustomPainter {
  _RingPainter(this.c, this.r, this.fade);
  final Offset c;
  final double r;
  final double fade;

  @override
  void paint(Canvas canvas, Size size) {
    if (r <= 0 || fade <= 0) return;
    const neon = Color(0xFF5AB8F0);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = neon.withValues(alpha: 0.55 * fade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = neon.withValues(alpha: 0.9 * fade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.r != r || old.fade != fade;
}

/// 하단 탭: 탭을 바꾸면 하늘색 빛줄기가 이전 탭에서 새 탭으로 스쳐 지나감
class NavComet extends StatefulWidget {
  const NavComet({super.key, required this.index, required this.count, required this.child});

  final int index;
  final int count;
  final Widget child;

  @override
  State<NavComet> createState() => _NavCometState();
}

class _NavCometState extends State<NavComet> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  late int _from = widget.index;

  @override
  void didUpdateWidget(NavComet old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      _from = old.index;
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 14,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, __) => CustomPaint(
                painter: _CometPainter(
                  from: _from,
                  to: widget.index,
                  count: widget.count,
                  t: _c.value,
                  active: _c.isAnimating,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CometPainter extends CustomPainter {
  _CometPainter({required this.from, required this.to, required this.count, required this.t, required this.active});
  final int from, to, count;
  final double t;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    if (!active || count == 0) return;
    const neon = Color(0xFF5AB8F0);
    final w = size.width / count;
    final x0 = w * (from + 0.5), x1 = w * (to + 0.5);
    final move = Curves.easeInOutCubic.transform((t / 0.75).clamp(0.0, 1.0));
    final head = x0 + (x1 - x0) * move;
    final fade = t < 0.75 ? 1.0 : 1 - (t - 0.75) / 0.25;
    final dir = x1 >= x0 ? 1.0 : -1.0;
    final tail = head - dir * (40 + 60 * (1 - (move - 0.5).abs() * 2).clamp(0.0, 1.0));
    final rect = Rect.fromLTRB(tail < head ? tail : head, 0, tail < head ? head : tail, 3);
    final shader = LinearGradient(
      colors: dir > 0
          ? [neon.withValues(alpha: 0), neon.withValues(alpha: 0.95 * fade)]
          : [neon.withValues(alpha: 0.95 * fade), neon.withValues(alpha: 0)],
    ).createShader(rect);
    // 빛 번짐 + 선
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.inflate(3), const Radius.circular(4)),
      Paint()
        ..shader = shader
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)), Paint()..shader = shader);
    // 머리 부분 작은 빛
    canvas.drawCircle(
      Offset(head, 1.5),
      5,
      Paint()
        ..color = neon.withValues(alpha: 0.8 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
  }

  @override
  bool shouldRepaint(_CometPainter old) => old.t != t || old.active != active;
}

/// 작은 로딩: ∞ 곡선을 따라 빛이 계속 도는 모양 (버튼 안 등)
class InfinityLoader extends StatefulWidget {
  const InfinityLoader({super.key, this.size = 28, this.color});

  final double size;
  final Color? color;

  @override
  State<InfinityLoader> createState() => _InfinityLoaderState();
}

class _InfinityLoaderState extends State<InfinityLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) => CustomPaint(
          painter: _InfinityLoaderPainter(_c.value, widget.color ?? AppColors.neon),
        ),
      ),
    );
  }
}

class _InfinityLoaderPainter extends CustomPainter {
  _InfinityLoaderPainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // ∞ 부분만 크게 보이도록 (32~68 구간을 꽉 채움)
    final s = size.width / 40;
    canvas.save();
    canvas.translate(-30 * s, -30 * s);
    canvas.scale(s);
    final path = infinityPath();
    final m = path.computeMetrics().first;
    // 흐린 바탕
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5,
    );
    // 돌아가는 빛
    final len = m.length, seg = len * 0.35, start = len * t;
    final p = Path()..addPath(m.extractPath(start, (start + seg).clamp(0, len)), Offset.zero);
    if (start + seg > len) p.addPath(m.extractPath(0, start + seg - len), Offset.zero);
    canvas.drawPath(
      p,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InfinityLoaderPainter old) => old.t != t || old.color != color;
}

/// 살짝만 지나쳤다 돌아오는 곡선 (easeOutBack 보다 약하게)
class _SoftBack extends Curve {
  const _SoftBack();

  @override
  double transformInternal(double t) {
    const s = 0.9; // 클수록 더 많이 지나침
    final u = t - 1;
    return u * u * ((s + 1) * u + s) + 1;
  }
}
