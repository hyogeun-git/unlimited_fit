import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/program.dart';
import 'busy.dart';
import '../i18n/i18n.dart';

/// 코치가 저장해 두는 프로그램 템플릿
class ProgramTemplate {
  ProgramTemplate({
    required this.id,
    required this.title,
    required this.notes,
    required this.trainingDays,
    required this.weekCount,
    required this.days,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String notes;
  final List<int> trainingDays;
  final int weekCount;
  final List<ProgramDay> days;
  final DateTime updatedAt;

  int get exerciseCount => days.fold(0, (n, d) => n + d.exercises.length);

  factory ProgramTemplate.fromMap(Map<String, dynamic> m) {
    final data = Map<String, dynamic>.from((m['data'] as Map?) ?? const {});
    final days = ((data['days'] as List?) ?? const []).map((d) {
      final dm = Map<String, dynamic>.from(d as Map);
      return ProgramDay(
        week: (dm['week'] as num).toInt(),
        day: (dm['day'] as num).toInt(),
        title: (dm['title'] as String?) ?? '',
        exercises: ((dm['exercises'] as List?) ?? const [])
            .map((e) => ProgramExercise.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
    }).toList();
    return ProgramTemplate(
      id: m['id'] as String,
      title: (m['title'] as String?) ?? '',
      notes: (m['notes'] as String?) ?? '',
      trainingDays: ((m['training_days'] as List?) ?? const [1, 3, 5])
          .map((e) => (e as num).toInt())
          .toList()
        ..sort(),
      weekCount: (m['week_count'] as num?)?.toInt() ?? 1,
      days: days,
      updatedAt: DateTime.parse(m['updated_at'] as String).toLocal(),
    );
  }
}

class TemplateService {
  static SupabaseClient get _db => Supabase.instance.client;

  static Future<List<ProgramTemplate>> mine() async {
    final rows = await _db
        .from('program_templates')
        .select()
        .order('updated_at', ascending: false);
    return rows.map(ProgramTemplate.fromMap).toList();
  }

  /// 지금 편집 중인 프로그램을 템플릿으로 저장
  static Future<void> saveFrom(Program p, String title, {int? weekCount}) async {
    return Busy.run<void>(() async {
      final days = p.days.where((d) => !d.isEmpty).toList()
        ..sort((a, b) => a.week != b.week ? a.week.compareTo(b.week) : a.day.compareTo(b.day));
      await _db.from('program_templates').insert({
        'coach_id': _db.auth.currentUser!.id,
        'title': title.trim(),
        'notes': p.notes.trim().isEmpty ? null : p.notes.trim(),
        'training_days': List.of(p.trainingDays)..sort(),
        'week_count': (weekCount ?? p.weekCount).clamp(1, 52),
        'data': {
          'days': [
            for (final d in days)
              {
                'week': d.week,
                'day': d.day,
                'title': d.title.trim(),
                'exercises': d.exercises.map((e) => e.toJson()).toList(),
              }
          ],
        },
      });
    }, tr('템플릿 저장 중…'));
  }

  static Future<void> delete(String id) async {
    return Busy.run<void>(() async {
      await _db.from('program_templates').delete().eq('id', id);
    }, tr('삭제 중…'));
  }
}
