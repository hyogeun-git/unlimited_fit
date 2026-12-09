import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../i18n/i18n.dart';
import '../services/analysis_service.dart';
import '../theme/app_colors.dart';
import '../widgets/common.dart';
import '../widgets/neon_widgets.dart';
import '../models/analysis_labels.dart';
import '../widgets/motion.dart';

/// 분석 준비: 영상에서 원판 가운데를 탭 → 분석 요청
class AnalysisSetupScreen extends StatefulWidget {
  const AnalysisSetupScreen({
    super.key,
    required this.videoId,
    required this.url,
    this.startMs,
    this.exerciseName,
    this.initialExercise,
    this.initialCamera,
    this.athleteId,
  });

  final String? athleteId; // 키 정보 확인용

  final String? exerciseName; // 기록의 종목 이름 (종목 자동 선택용)
  final String? initialExercise; // 다시 분석할 때 예전 선택
  final String? initialCamera;

  /// 종목 이름으로 분석 종류 맞히기
  static String guessExercise(String? name) => guessAnalysisExercise(name);

  final String videoId;
  final String url;
  final int? startMs; // 자른 영상이면 시작 위치

  @override
  State<AnalysisSetupScreen> createState() => _AnalysisSetupScreenState();
}

class _AnalysisSetupScreenState extends State<AnalysisSetupScreen> {
  late final VideoPlayerController _c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
  Object? _error;
  Offset? _pick; // 원판 가운데 (영상 크기 대비 0~1)
  double _rN = 0.07; // 원판 세로 반지름 (영상 높이 대비)
  Size _box = Size.zero; // 영상이 그려진 크기 (픽셀)

  // 드래그: move = 원 옮기기, resize = 위쪽 손잡이로 크기 조절
  String? _drag;
  Offset _grab = Offset.zero;
  int? _pointer; // 지금 원을 만지는 손가락 (두 손가락 무시)

  /// 원 그림만 다시 그리기 (끌 때 매 프레임 화면 전체를 새로 만들면 느려서)
  final _plateTick = ValueNotifier<int>(0);

  void _changed({bool wasEmpty = false}) {
    _plateTick.value++;
    if (wasEmpty) setState(() {}); // 처음 원이 생길 때만 안내 문구 바꾸기
  }

  /// 원판 세로 반지름 (화면 픽셀)
  double? get _radiusPx => _pick == null || _box.isEmpty ? null : _rN * _box.height;

  Offset _toPx(Offset n) => Offset(n.dx * _box.width, n.dy * _box.height);
  Offset _toN(Offset px) => Offset(
        (px.dx / _box.width).clamp(0.0, 1.0),
        (px.dy / _box.height).clamp(0.0, 1.0),
      );

  void _setRadiusPx(double r) => _rN = r.clamp(6.0, _box.height * 0.45).toDouble() / _box.height;

  /// 손가락이 닿는 순간 바로 반응 (탭·드래그 구분 대기 없음)
  void _onDown(PointerDownEvent e) {
    if (_pointer != null || _track == 'joint') return; // 관절 자동은 찍을 필요 없음
    _pointer = e.pointer;
    if (_c.value.isPlaying) _c.pause();
    final pos = e.localPosition;
    final c = _pick;
    if (c == null) {
      _pick = _toN(pos); // 처음: 그 자리에 원
      _drag = 'move';
      _grab = Offset.zero;
      _changed(wasEmpty: true);
      return;
    }
    final cp = _toPx(c), r = _radiusPx!;
    final handle = cp - Offset(0, r);
    if (_track == 'plate' && (pos - handle).distance < 32) {
      // 원판만 크기 조절
      _drag = 'resize'; // 위쪽 손잡이: 크기 (원판만)
    } else if ((pos - cp).distance < r + 24) {
      _drag = 'move'; // 원 안쪽: 잡은 자리 그대로 옮기기
      _grab = pos - cp;
    } else {
      _pick = _toN(pos); // 원 밖: 그리로 옮기기
      _drag = 'move';
      _grab = Offset.zero;
    }
    _changed();
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    final c = _pick;
    if (c == null || _drag == null) return;
    final pos = e.localPosition;
    if (_drag == 'move') {
      _pick = _toN(pos - _grab);
    } else {
      _setRadiusPx((pos - _toPx(c)).distance);
    }
    _changed();
  }

  void _onUp(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _drag = null;
    _changed();
  }

  /// 버튼으로 1픽셀씩 미세 조정
  void _nudge(double dx, double dy) {
    final c = _pick;
    if (c == null) return;
    _pick = _toN(_toPx(c) + Offset(dx, dy));
    _changed();
  }

  void _resizeBy(double d) {
    final r = _radiusPx;
    if (r == null) return;
    _setRadiusPx(r + d);
    _changed();
  }

  double _plateCm = 45;
  bool _pose = true;
  late String _exercise = widget.initialExercise ?? AnalysisSetupScreen.guessExercise(widget.exerciseName);
  late String? _camera = widget.initialCamera; // 정확도 표시용 (측면=각도, 정면=좌우 대칭)
  // 예전 종목 값(풀업 등)이면 새 분류로
  late String _track = defaultTrack(_exercise); // plate 원판(m/s) / point 움직이는 지점(상대 속도)
  final _customCm = TextEditingController();

  /// 지점 추적은 크기를 안 정해도 돼요: 무늬 비교용으로 화면 높이의 5% 원을 씀
  static const _pointR = 0.05;

  void _setExercise(String e) => setState(() {
        _exercise = e;
        _setTrackRaw(defaultTrack(e));
      });

  void _setTrack(String t) => setState(() => _setTrackRaw(t));

  void _setTrackRaw(String t) {
    _track = t;
    if (t == 'point' || t == 'auto') _rN = _pointR;
    _plateTick.value++;
  }

  bool _manualTrack = false; // "직접 고르기" 펼침

  @override
  void initState() {
    super.initState();
    if (!analysisExercises.contains(_exercise)) _exercise = guessAnalysisExercise(widget.exerciseName);
    _track = defaultTrack(_exercise);
    if (_track == 'point' || _track == 'auto') _rN = _pointR;
    _c.initialize().then((_) async {
      final s = widget.startMs;
      if (s != null && s > 0) await _c.seekTo(Duration(milliseconds: s));
      if (mounted) setState(() {});
    }).catchError((e) {
      if (mounted) setState(() => _error = e);
    });
  }

  @override
  void dispose() {
    _plateTick.dispose();
    _customCm.dispose();
    _c.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final p = _pick;
    final r = _radiusPx;
    // 관절 자동·자동은 찍지 않아도 됨 (자동은 찍으면 그 지점도 후보로 비교)
    final joint = _track == 'joint' || (_track == 'auto' && p == null);
    if (p == null && !joint) {
      showMessage(context, tr('원판 가운데를 영상에서 눌러 주세요.'));
      return;
    }
    if (!joint && (r == null || r < 4)) {
      showMessage(context, tr('원판 위를 탭해서 원을 만들어 주세요.'));
      return;
    }
    if (_camera == null) {
      showMessage(context, tr('카메라 방향을 골라 주세요.'));
      return;
    }
    double plateCm = _plateCm;
    if (_track == 'plate' && _plateCm == 0) {
      final v = double.tryParse(_customCm.text.trim().replaceAll(',', '.'));
      if (v == null || v < 10 || v > 60) {
        showMessage(context, tr('원판 지름은 10~60cm 사이로 적어 주세요.'));
        return;
      }
      plateCm = v;
    }
    _c.pause();
    try {
      await AnalysisService.request(
        videoId: widget.videoId,
        barX: p?.dx ?? 0.5,
        barY: p?.dy ?? 0.5,
        tMs: _c.value.position.inMilliseconds,
        plateM: (_track == 'plate' ? plateCm : 45) / 100,
        wantPose: _pose,
        track: _track,
        scale: _track == 'plate' ? 'plate' : 'relative',
        exercise: _exercise,
        camera: _camera,
        // 자동에서 찍었으면 그 지점 크기를 보내서 후보로 쓰게
        barR: (_track == 'joint' || p == null || r == null) ? null : (r / _box.height).clamp(0.005, 0.5),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _c.value;
    return Scaffold(
      appBar: AppBar(title: Text(tr('영상 분석 준비'))),
      body: _error != null
          ? Center(child: Text(tr('영상을 재생하지 못했어요.\n{0}', [_error])))
          : !v.isInitialized
              ? const Center(child: InfinityLoader())
              : LayoutBuilder(builder: (context, outer) {
                  // 영상 칸은 스크롤 밖에 고정 → 원을 끌 때 화면이 같이 움직이지 않음
                  if (outer.maxWidth >= 900) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: Padding(padding: const EdgeInsets.all(16), child: _editor(v))),
                        SizedBox(
                          width: 400,
                          child: ListView(padding: const EdgeInsets.fromLTRB(0, 16, 16, 24), children: _options()),
                        ),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      SizedBox(
                        height: math.min(outer.maxHeight * 0.62, 640),
                        child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: _editor(v)),
                      ),
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          children: [MaxWidth(width: 640, child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: _options(),
                          ))],
                        ),
                      ),
                    ],
                  );
                }),
    );
  }

  /// 영상 + 원판 원 + 장면 고르기 + 미세 조정
  Widget _editor(VideoPlayerValue v0) {
    final v = v0;
    final dur = v.duration.inMilliseconds.toDouble();
    final small = MediaQuery.sizeOf(context).width < 600;
    return Column(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Container(
              color: Colors.black,
              child: Center(
                child: AspectRatio(
                  aspectRatio: v.aspectRatio,
                  child: LayoutBuilder(builder: (context, box) {
                    _box = Size(box.maxWidth, box.maxHeight);
                    final c = _pick;
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: _onDown,
                      onPointerMove: _onMove,
                      onPointerUp: _onUp,
                      onPointerCancel: _onUp,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          VideoPlayer(_c),
                          if (_track == 'joint')
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: Container(
                                margin: const EdgeInsets.all(12),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(tr('관절만 따라가기: 영상에서 찍을 필요 없어요'),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                              ),
                            )
                          else if (c != null)
                            CustomPaint(
                              painter: _PlatePainter(
                                repaint: _plateTick,
                                read: () => _pick == null ? null : (_toPx(_pick!), _radiusPx!, _drag),
                                point: _track == 'point' || _track == 'auto',
                                label: _track == 'plate'
                                    ? (_plateCm == 0 ? '⌀ ${_customCm.text.trim()}cm' : '⌀ ${_plateCm.round()}cm')
                                    : tr('추적 지점'),
                              ),
                            )
                          else
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: Container(
                                margin: const EdgeInsets.all(12),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                    _track == 'plate'
                                        ? tr('바벨 원판 위를 탭하세요')
                                        : _track == 'auto'
                                            ? tr('자동: 안 찍어도 돼요 · 찍으면 그 지점도 비교해요')
                                            : tr('가장 크게 움직이는 곳(덤벨·머리 등)을 탭하세요'),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                              ),
                            ),
                        ],
                      ),
                    );
                  }),
                ),
              ),
            ),
          ),
        ),
        // 장면 고르기 (영상 위치가 바뀔 때 이 줄만 다시 그림)
        ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: _c,
          builder: (context, v, _) => Row(
          children: [
            IconButton(
              tooltip: tr('한 프레임 뒤로'),
              visualDensity: VisualDensity.compact,
              onPressed: () => _c.seekTo(v.position - const Duration(milliseconds: 33)),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Slider(
                value: v.position.inMilliseconds.toDouble().clamp(0.0, dur <= 0 ? 1.0 : dur).toDouble(),
                max: dur <= 0 ? 1 : dur,
                onChanged: (x) => _c.seekTo(Duration(milliseconds: x.round())),
              ),
            ),
            IconButton(
              tooltip: tr('한 프레임 앞으로'),
              visualDensity: VisualDensity.compact,
              onPressed: () => _c.seekTo(v.position + const Duration(milliseconds: 33)),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        )),
        // 미세 조정 (원이 있을 때)
        if (_pick != null && _track != 'joint' && _track != 'auto')
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: small ? 0 : 4,
            children: [
              if (_track == 'plate') ...[
                _tinyBtn(Icons.remove_circle_outline_rounded, tr('원 작게'), () => _resizeBy(-1)),
                Text(tr('크기'), style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                _tinyBtn(Icons.add_circle_outline_rounded, tr('원 크게'), () => _resizeBy(1)),
                const SizedBox(width: 10),
              ],
              _tinyBtn(Icons.arrow_back_rounded, tr('왼쪽으로'), () => _nudge(-1, 0)),
              _tinyBtn(Icons.arrow_upward_rounded, tr('위로'), () => _nudge(0, -1)),
              _tinyBtn(Icons.arrow_downward_rounded, tr('아래로'), () => _nudge(0, 1)),
              _tinyBtn(Icons.arrow_forward_rounded, tr('오른쪽으로'), () => _nudge(1, 0)),
            ],
          ),
      ],
    );
  }

  Widget _tinyBtn(IconData icon, String tip, VoidCallback onTap) => IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        iconSize: 22,
        onPressed: onTap,
        icon: Icon(icon, color: AppColors.neon),
      );

  /// 아래 설정들 (종목 · 추적할 곳 · 속도 기준 · 카메라 방향 · 스켈레톤 · 요청)
  List<Widget> _options() {
    final p = _pick;
    Widget hint(String t) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(t, style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
        );
    Widget chips<T>(List<(T, String)> items, T selected, ValueChanged<T> onSel) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final it in items)
              ChoiceChip(label: Text(it.$2), selected: selected == it.$1, onSelected: (_) => onSel(it.$1)),
          ],
        );
    final plate = _track == 'plate';
    return [
      Text(
        _track == 'joint' || (_track == 'auto' && p == null)
            ? tr('그대로 분석 요청을 누르면 돼요. 영상 전체를 훑어서 진짜 렙만 골라내요 (덤벨 들기·자세 잡기는 자동으로 빼요).')
            : p == null
            ? (plate
                ? tr('① 원판이 잘 보이는 장면 아무 데서나 바벨 원판 위를 탭하세요. 시작 지점을 맞출 필요는 없어요.')
                : tr('① 따라갈 곳이 잘 보이는 장면 아무 데서나 가장 크게 움직이는 곳(덤벨·머리 등)을 탭하세요.'))
            : (plate
                ? tr('② 원 안쪽을 끌어서 맞추고, 위쪽 동그란 손잡이로 크기를 맞춰 주세요. 버튼으로 1칸씩 미세 조정할 수 있어요.')
                : tr('② 원을 끌어서 따라갈 곳의 가운데에 맞춰 주세요. 크기는 안 맞춰도 돼요.')),
        style: TextStyle(color: p == null ? AppColors.textSub : AppColors.neon, height: 1.45),
      ),
      hint(plate
          ? tr('바벨에 끼운 가장 바깥쪽 원판을 골라 주세요. 대각선 영상은 위아래 크기에 맞추면 돼요.')
          : tr('덤벨 끝, 케틀벨, 풀업·딥스는 머리처럼 움직이는 동안 계속 보이는 곳이 좋아요.')),
      const SizedBox(height: 14),
      SectionTitle(tr('종목')),
      chips<String>([for (final e in analysisExercises) (e, exerciseLabel(e))], _exercise, _setExercise),
      hint(tr('종목에 맞춰 렙을 세는 기준과 보여 줄 관절이 달라져요.')),
      const SizedBox(height: 12),
      SectionTitle(tr('따라갈 곳')),
      chips<String>([('plate', trackLabel('plate')), ('auto', trackLabel('auto'))], _track, _setTrack),
      // 고급: 자동이 잘 안 될 때만 쓰는 선택지 (평소엔 접혀 있음)
      if (_manualTrack || _track == 'joint' || _track == 'point') ...[
        const SizedBox(height: 10),
        Text(tr('직접 고르기 · 자동이 잘 안 될 때'),
            style: TextStyle(color: AppColors.textMuted, fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        chips<String>([('joint', trackLabel('joint')), ('point', trackLabel('point'))], _track, _setTrack),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            // 접으면 자동으로 돌아감 (원판을 골랐으면 그대로)
            onPressed: () => setState(() {
              _manualTrack = false;
              if (_track == 'joint' || _track == 'point') _setTrackRaw('auto');
            }),
            child: Text(tr('접기 ▴'), style: const TextStyle(fontSize: 12)),
          ),
        ),
      ] else
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _manualTrack = true),
            child: Text(tr('직접 고르기 ▾'), style: const TextStyle(fontSize: 12)),
          ),
        ),
      hint(switch (_track) {
        'plate' => tr('원판 지름을 자로 써서 실제 속도(m/s)를 재요.'),
        'auto' => tr('자동: 관절(손목·머리 등)과 찍은 곳(찍었다면)을 둘 다 따라가 보고 더 잘 된 쪽을 골라요. 보통은 아무것도 안 찍어도 돼요.'),
        'joint' => tr('관절만: 스켈레톤에서 가장 크게 움직이는 관절(손목·머리 등)만 따라가요. 찍을 필요 없어요.'),
        _ => tr('찍은 곳만: 찍은 곳의 생김새만 따라가요. 비슷한 물건(덤벨 랙·거울)이 많으면 놓칠 수 있어요.'),
      }),
      if (!plate) hint(tr('속도는 렙끼리 비교해요 (가장 빠른 렙 = 100%). 속도 감소·렙 일관성은 그대로 볼 수 있어요.')),
      hint(tr('렙 시작 찾기와 준비 동작(덤벨 들기·자세 잡기) 빼기는 어떤 설정이든 자동으로 해요.')),
      if (plate) ...[
        const SizedBox(height: 12),
        SectionTitle(tr('원판 지름')),
        chips<double>([
          (45.0, tr('45cm (표준 원판·범퍼)')),
          (40.0, '40cm'),
          (35.0, '35cm'),
          (30.0, '30cm'),
          (0.0, tr('직접 입력')),
        ], _plateCm, (x) => setState(() => _plateCm = x)),
        if (_plateCm == 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SizedBox(
              width: 200,
              child: TextField(
                controller: _customCm,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: tr('원판 지름'), suffixText: 'cm', hintText: '45'),
                onChanged: (_) => _plateTick.value++,
              ),
            ),
          ),
        hint(tr('원판 브랜드마다 지름이 달라요. 줄자로 잰 실제 지름을 적으면 속도가 정확해져요.')),
      ],
      const SizedBox(height: 12),
      SectionTitle(tr('카메라 방향')),
      chips<String>([
        ('side', tr('옆 (측면)')),
        ('front', tr('정면')),
        ('back', tr('후면')),
        ('diagonal', tr('대각선')),
        ('head', tr('머리·발 쪽')),
      ], _camera ?? '', (x) => setState(() => _camera = x)),
      hint(switch (_camera) {
        'side' => tr('✓ 측면: 관절 각도(무릎·엉덩이·팔꿈치)가 정확해요.'),
        'front' || 'back' => tr('✓ 정면·후면: 좌우 대칭(무릎 모임·어깨·골반 기울기)이 정확해요.'),
        null => tr('정확도 표시에 써요. 측면은 관절 각도, 정면은 좌우 대칭이 정확해요.'),
        _ => tr('△ 이 방향의 관절 각도는 참고용이에요. 바 경로·속도는 그대로 정확해요.'),
      }),
      const SizedBox(height: 8),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('관절 스켈레톤 표시')),
        subtitle: Text(tr('켜면 종목에 중요한 관절({0})과 각도만 영상 위에 그려요. 재생 화면에서 바꿀 수 있어요.',
            [jointsLabel(defaultJoints(_exercise))])),
        value: _pose,
        onChanged: (x) => setState(() => _pose = x),
      ),
      const SizedBox(height: 12),
      NeonButton(text: tr('분석 요청'), onPressed: _submit),
      const SizedBox(height: 8),
      Text(tr('분석 PC가 켜져 있으면 보통 1~2분 안에 끝나고, 끝나면 알림이 와요.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
    ];
  }
}

/// 원판 표시: 원 + 가운데 십자 + 위쪽 크기 손잡이
///  끄는 동안은 repaint 알림으로 그림만 다시 그림 (빠름)
class _PlatePainter extends CustomPainter {
  _PlatePainter({required Listenable repaint, required this.read, required this.label, this.point = false})
      : super(repaint: repaint);

  final bool point; // 움직이는 지점 (크기 손잡이 없음)

  final (Offset, double, String?)? Function() read; // (가운데, 반지름, 끄는 중)
  final String label;

  static const _neon = Color(0xFF5AB8F0);

  @override
  void paint(Canvas canvas, Size size) {
    final st = read();
    if (st == null) return;
    final (center, r, active) = st;
    canvas.drawCircle(center, r, Paint()..color = _neon.withValues(alpha: active == null ? 0.12 : 0.2));
    canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = _neon
          ..style = PaintingStyle.stroke
          ..strokeWidth = active == null ? 2.5 : 3.5);
    // 가운데 십자 (원판 가운데 = 바 위치)
    final cross = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.5;
    final k = math.min(10.0, r * 0.3);
    canvas.drawLine(center - Offset(k, 0), center + Offset(k, 0), cross);
    canvas.drawLine(center - Offset(0, k), center + Offset(0, k), cross);
    // 반지름 점선 + 위쪽 손잡이 (원판만)
    if (point) {
      _labelAt(canvas, size, center, r);
      return;
    }
    final handle = center - Offset(0, r);
    final dash = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;
    for (var y = 0.0; y < r - 10; y += 7) {
      canvas.drawLine(center - Offset(0, y), center - Offset(0, math.min(y + 3.5, r)), dash);
    }
    final hr = active == 'resize' ? 12.0 : 9.0;
    canvas.drawCircle(handle, hr + 2, Paint()..color = Colors.white);
    canvas.drawCircle(handle, hr, Paint()..color = _neon);
    _labelAt(canvas, size, center, r);
  }

  void _labelAt(Canvas canvas, Size size, Offset center, double r) {
    final tp = TextPainter(
      text: TextSpan(text: label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
      textDirection: TextDirection.ltr,
    )..layout();
    final at = Offset(center.dx - tp.width / 2, math.min(center.dy + r + 6, size.height - tp.height - 2));
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(at.dx - 5, at.dy - 2, tp.width + 10, tp.height + 4), const Radius.circular(6)),
        Paint()..color = Colors.black.withValues(alpha: 0.6));
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_PlatePainter old) => true;
}
