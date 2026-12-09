import 'package:flutter/material.dart';

import '../../models/program.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/day_log_view.dart';
import '../../i18n/i18n.dart';

/// 애슬릿 > 원하는 날의 운동 기록 (프로그램 탭에서 진입)
/// 정해진 날과 다른 날 운동해도 여기서 기록할 수 있음
class DayLogScreen extends StatelessWidget {
  const DayLogScreen({super.key, required this.program, required this.day});

  final Program program;
  final ProgramDay day;

  @override
  Widget build(BuildContext context) {
    final date = program.dateOf(day.week, day.day);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('W{0} {1}요일 {2}{3}', [day.week, weekdayName(day.day), fmtMonthDay(date), day.title.isNotEmpty ? ' · ${day.title}' : ''])),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 40),
        children: [
          MaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('{0} · {1} 코치', [program.title, program.coachLabel]),
                    style: TextStyle(color: AppColors.textMuted)),
                const SizedBox(height: 12),
                DayLogView(program: program, day: day),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
