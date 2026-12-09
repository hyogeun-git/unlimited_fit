import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/i18n.dart';
import '../services/rest_timer.dart';
import '../theme/app_colors.dart';

/// 화면 아래에 떠 있는 휴식 타이머 (앱 전체)
class RestTimerBar extends StatefulWidget {
  const RestTimerBar({super.key});

  @override
  State<RestTimerBar> createState() => _RestTimerBarState();
}

class _RestTimerBarState extends State<RestTimerBar> {
  Timer? _tick;
  bool _finished = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    RestTimer.state.addListener(_onState);
    _onState();
  }

  @override
  void dispose() {
    RestTimer.state.removeListener(_onState);
    _tick?.cancel();
    _hide?.cancel();
    super.dispose();
  }

  void _onState() {
    _hide?.cancel();
    final s = RestTimer.state.value;
    if (s == null) {
      _tick?.cancel();
      _tick = null;
      if (mounted) setState(() => _finished = false);
      return;
    }
    _finished = false;
    _tick ??= Timer.periodic(const Duration(milliseconds: 250), (_) => _onTick());
    if (mounted) setState(() {});
  }

  void _onTick() {
    final s = RestTimer.state.value;
    if (s == null) return;
    if (s.leftSec == 0 && !_finished) {
      _finished = true;
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
      // 잠깐 "휴식 끝" 보여주고 닫기
      _hide = Timer(const Duration(seconds: 6), RestTimer.stop);
    }
    if (mounted) setState(() {});
  }

  String _fmt(int sec) =>
      '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final s = RestTimer.state.value;
    if (s == null) return const SizedBox.shrink();
    final left = s.leftSec;
    final progress = s.totalSec == 0 ? 0.0 : 1 - left / s.totalSec;
    final done = left == 0;
    return SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          // 아래 탭 메뉴를 가리지 않게
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 88),
          child: Material(
            color: Colors.transparent,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 460),
              decoration: BoxDecoration(
                color: done ? AppColors.neon : AppColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.neon, width: 1.4),
                boxShadow: const [
                  BoxShadow(color: Colors.black54, blurRadius: 16, offset: Offset(0, 6)),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    minHeight: 3,
                    backgroundColor: AppColors.line,
                    color: done ? AppColors.onNeon : AppColors.neon,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                    child: Row(
                      children: [
                        Icon(done ? Icons.notifications_active_rounded : Icons.timer_rounded,
                            color: done ? AppColors.onNeon : AppColors.neon, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                done ? tr('휴식 끝! 다음 세트 시작') : _fmt(left),
                                style: TextStyle(
                                  fontSize: done ? 16 : 22,
                                  fontWeight: FontWeight.w900,
                                  color: done ? AppColors.onNeon : AppColors.white,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              Text(
                                s.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: done ? AppColors.onNeon : AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                        if (!done) ...[
                          _btn('-15', () => RestTimer.add(-15)),
                          _btn('+15', () => RestTimer.add(15)),
                        ],
                        // (앱 맨 위에 있어서 툴팁은 못 씀)
                        IconButton(
                          onPressed: RestTimer.stop,
                          icon: Icon(done ? Icons.close_rounded : Icons.skip_next_rounded,
                              color: done ? AppColors.onNeon : AppColors.white),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _btn(String text, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: SizedBox(
          height: 32,
          child: OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              side: BorderSide(color: AppColors.line2),
              foregroundColor: AppColors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: Text(text, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      );
}
