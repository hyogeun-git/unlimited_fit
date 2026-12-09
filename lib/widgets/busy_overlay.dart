import 'dart:async';

import 'package:flutter/material.dart';

import '../services/busy.dart';
import '../theme/app_colors.dart';
import '../i18n/i18n.dart';
import 'motion.dart';

/// 앱 전체 위에 덮는 로딩 화면.
/// 작업이 0.25초 넘게 걸릴 때만 보여서 빠른 작업은 깜빡이지 않아요.
class BusyOverlay extends StatefulWidget {
  const BusyOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<BusyOverlay> createState() => _BusyOverlayState();
}

class _BusyOverlayState extends State<BusyOverlay> {
  bool _show = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    Busy.count.addListener(_onChange);
  }

  @override
  void dispose() {
    Busy.count.removeListener(_onChange);
    _timer?.cancel();
    super.dispose();
  }

  void _onChange() {
    if (Busy.count.value > 0) {
      _timer ??= Timer(const Duration(milliseconds: 250), () {
        if (mounted && Busy.count.value > 0) setState(() => _show = true);
      });
    } else {
      _timer?.cancel();
      _timer = null;
      if (_show && mounted) setState(() => _show = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_show)
          Positioned.fill(
            child: AbsorbPointer(
              child: Material(
                color: Colors.black.withValues(alpha: 0.45),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.neon.withValues(alpha: 0.4)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const InfinityLoader(size: 40),
                        const SizedBox(height: 14),
                        ValueListenableBuilder<String>(
                          valueListenable: Busy.message,
                          builder: (_, text, __) => Text(
                            tr(text),
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
