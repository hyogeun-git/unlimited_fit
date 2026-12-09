import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../services/rest_timer.dart';
import '../theme/app_colors.dart';
import 'common.dart';
import '../services/units.dart';
import 'motion.dart';

/// 설정 > 운동 설정 (휴식 타이머 등, 이 기기에 저장)
class WorkoutPrefsCard extends StatefulWidget {
  const WorkoutPrefsCard({super.key});

  @override
  State<WorkoutPrefsCard> createState() => _WorkoutPrefsCardState();
}

class _WorkoutPrefsCardState extends State<WorkoutPrefsCard> {
  static const _choices = [60, 90, 120, 150, 180, 240, 300];

  String _label(int s) => s % 60 == 0
      ? tr('{0}분', [s ~/ 60])
      : tr('{0}분 {1}초', [s ~/ 60, s % 60]);

  @override
  Widget build(BuildContext context) {
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 무게 단위
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('무게 단위'), style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(tr('기록은 그대로 두고 화면에서만 바꿔 보여줘요.'),
                        style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                  ],
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: Units.lb,
                builder: (_, lb, __) => SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('kg')),
                    ButtonSegment(value: true, label: Text('lb')),
                  ],
                  selected: {lb},
                  onSelectionChanged: (s) => Units.set(s.first),
                ),
              ),
            ],
          ),
          Divider(height: 24, color: AppColors.line),
          ValueListenableBuilder<bool>(
            valueListenable: RestTimer.auto,
            builder: (_, on, __) => FadeIn(child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('휴식 타이머 자동 시작'),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                  tr('세트를 완료(✓)하면 프로그램의 휴식 시간으로 타이머가 시작돼요.'),
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              value: on,
              onChanged: (v) => setState(() => RestTimer.setAuto(v)),
            )),
          ),
          Row(
            children: [
              Expanded(
                child: Text(tr('휴식 시간이 없는 종목의 기본 휴식'),
                    style: const TextStyle(fontSize: 14)),
              ),
              DropdownButton<int>(
                value: _choices.contains(RestTimer.defaultSec)
                    ? RestTimer.defaultSec
                    : 90,
                underline: const SizedBox(),
                items: [
                  for (final s in _choices)
                    DropdownMenuItem(value: s, child: Text(_label(s))),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => RestTimer.setDefault(v));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
