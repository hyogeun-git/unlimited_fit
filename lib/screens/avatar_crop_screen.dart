import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../widgets/neon_widgets.dart';
import '../i18n/i18n.dart';
import '../widgets/motion.dart';

/// 프로필 사진 자르기: 동그라미 안에 보일 부분을 손가락(마우스)으로 옮기고 확대
/// 결과: 512×512 PNG (프로필에서는 동그랗게 보임). 취소하면 null
class AvatarCropScreen extends StatefulWidget {
  const AvatarCropScreen({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  State<AvatarCropScreen> createState() => _AvatarCropScreenState();
}

class _AvatarCropScreenState extends State<AvatarCropScreen> {
  ui.Image? _image;
  Object? _error;
  bool _saving = false;

  double _view = 300; // 자르는 정사각형 한 변 (화면 크기에 맞춰 바뀜)
  double _zoom = 1; // 1 = 동그라미를 꽉 채우는 크기
  Offset _offset = Offset.zero; // 사진 왼쪽 위 위치 (정사각형 기준)

  double _startZoom = 1;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      if (!mounted) return;
      setState(() => _image = frame.image);
      _center();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  /// 동그라미를 꽉 채우는 기본 배율
  double get _baseScale {
    final img = _image!;
    return math.max(_view / img.width, _view / img.height);
  }

  double get _scale => _baseScale * _zoom;

  void _center() {
    final img = _image!;
    setState(() {
      _zoom = 1;
      _offset = Offset((_view - img.width * _baseScale) / 2, (_view - img.height * _baseScale) / 2);
    });
  }

  /// 사진이 동그라미 밖으로 비지 않게 위치 제한
  Offset _clamp(Offset o, double scale) {
    final img = _image!;
    final w = img.width * scale, h = img.height * scale;
    return Offset(o.dx.clamp(_view - w, 0.0).toDouble(), o.dy.clamp(_view - h, 0.0).toDouble());
  }

  /// 가운데를 기준으로 확대·축소
  void _setZoom(double z, {Offset? focal}) {
    final img = _image;
    if (img == null) return;
    final newZoom = z.clamp(1.0, 5.0).toDouble();
    final f = focal ?? Offset(_view / 2, _view / 2);
    final oldScale = _scale;
    final pointOnImage = (f - _offset) / oldScale;
    final newScale = _baseScale * newZoom;
    setState(() {
      _zoom = newZoom;
      _offset = _clamp(f - pointOnImage * newScale, newScale);
    });
  }

  Future<void> _done() async {
    final img = _image;
    if (img == null) return;
    setState(() => _saving = true);
    try {
      const out = 512.0;
      final src = Rect.fromLTWH(-_offset.dx / _scale, -_offset.dy / _scale, _view / _scale, _view / _scale);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(img, src, const Rect.fromLTWH(0, 0, out, out),
          Paint()..filterQuality = FilterQuality.high);
      final picture = recorder.endRecording();
      final result = await picture.toImage(out.toInt(), out.toInt());
      final data = await result.toByteData(format: ui.ImageByteFormat.png);
      result.dispose();
      if (!mounted) return;
      Navigator.of(context).pop(data!.buffer.asUint8List());
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showMessage(context, tr('사진을 자르지 못했어요: {0}', [e]));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(tr('사진 자르기')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: (_image == null || _saving) ? null : _done,
              child: Text(_saving ? tr('저장 중…') : tr('완료')),
            ),
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Text(tr('사진을 열지 못했어요.\n{0}', [_error]), textAlign: TextAlign.center))
          : _image == null
              ? const Center(child: InfinityLoader())
              : LayoutBuilder(builder: (context, c) {
                  final size = math.min(math.min(c.maxWidth - 32, c.maxHeight - 220), 420.0);
                  if ((size - _view).abs() > 1) {
                    // 화면 크기가 바뀌면 같은 위치를 유지하며 다시 맞춤
                    final ratio = size / _view;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      setState(() {
                        _view = size;
                        _offset = _clamp(_offset * ratio, _scale);
                      });
                    });
                  }
                  return Column(
                    children: [
                      const SizedBox(height: 20),
                      Text(tr('동그라미 안에 보일 부분을 맞춰 주세요'),
                          style: TextStyle(color: Colors.white70)),
                      const SizedBox(height: 4),
                      Text(tr('끌어서 옮기기 · 두 손가락(또는 마우스 휠)으로 확대'),
                          style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                      const SizedBox(height: 16),
                      Center(
                        child: Listener(
                          // PC: 마우스 휠로 확대·축소
                          onPointerSignal: (e) {
                            if (e is PointerScrollEvent) {
                              _setZoom(_zoom * (e.scrollDelta.dy > 0 ? 0.92 : 1.08), focal: e.localPosition);
                            }
                          },
                          child: GestureDetector(
                            onScaleStart: (_) => _startZoom = _zoom,
                            onScaleUpdate: (d) {
                              if (d.pointerCount > 1) {
                                _setZoom(_startZoom * d.scale, focal: d.localFocalPoint);
                              }
                              setState(() => _offset = _clamp(_offset + d.focalPointDelta, _scale));
                            },
                            onDoubleTap: _center,
                            child: SizedBox(
                              width: _view,
                              height: _view,
                              child: ClipRect(
                                child: CustomPaint(
                                  painter: _CropPainter(_image!, _offset, _scale),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: _view,
                        child: Row(
                          children: [
                            Icon(Icons.zoom_out_rounded, color: AppColors.textMuted),
                            Expanded(
                              child: Slider(
                                value: _zoom,
                                min: 1,
                                max: 5,
                                onChanged: (v) => _setZoom(v),
                              ),
                            ),
                            Icon(Icons.zoom_in_rounded, color: AppColors.textMuted),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _center,
                        icon: const Icon(Icons.center_focus_strong_rounded, size: 18),
                        label: Text(tr('처음 위치로')),
                      ),
                    ],
                  );
                }),
    );
  }
}

/// 사진 + 동그라미 밖 어둡게 + 동그라미 테두리
class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.offset, this.scale);

  final ui.Image image;
  final Offset offset;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Rect.fromLTWH(offset.dx, offset.dy, image.width * scale, image.height * scale);
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        dst,
        Paint()..filterQuality = FilterQuality.medium);

    final full = Path()..addRect(Offset.zero & size);
    final circle = Path()..addOval(Offset.zero & size);
    canvas.drawPath(Path.combine(PathOperation.difference, full, circle),
        Paint()..color = Colors.black.withValues(alpha: 0.6));
    canvas.drawCircle(size.center(Offset.zero), size.width / 2 - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = AppColors.neon);
  }

  @override
  bool shouldRepaint(covariant _CropPainter old) =>
      old.image != image || old.offset != offset || old.scale != scale;
}
