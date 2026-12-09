import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/body.dart';
import '../../models/metrics.dart';
import '../../models/program.dart';
import '../../models/workout_log.dart';
import '../../services/body_service.dart';
import '../../services/log_service.dart';
import '../../services/program_service.dart';
import '../../services/sheet_import.dart';
import '../../services/template_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/neon_widgets.dart';
import '../../widgets/rpe_gap_chip.dart';
import '../../i18n/i18n.dart';
import '../../services/units.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../widgets/athlete_info_view.dart';
import '../../widgets/motion.dart';

/// 자주 쓰는 종목 (자동완성 기본 목록)
const _exerciseCatalogKo = [
  '백 스쿼트', '프론트 스쿼트', '하이바 스쿼트', '로우바 스쿼트', '박스 스쿼트', '고블릿 스쿼트', // i18n-ignore
  '벤치 프레스', '인클라인 벤치 프레스', '클로즈 그립 벤치 프레스', '덤벨 벤치 프레스', '스포토 벤치 프레스', // i18n-ignore
  '데드리프트', '스모 데드리프트', '루마니안 데드리프트', '스티프 레그 데드리프트', '트랩바 데드리프트', // i18n-ignore
  '오버헤드 프레스', '푸시 프레스', '덤벨 숄더 프레스', // i18n-ignore
  '중량 풀업', '풀업', '친업', '랫 풀다운', '바벨 로우', '펜들레이 로우', '덤벨 로우', '시티드 케이블 로우', // i18n-ignore
  '중량 딥스', '딥스', '푸시업', // i18n-ignore
  '레그 프레스', '불가리안 스플릿 스쿼트', '런지', '레그 익스텐션', '레그 컬', '힙 쓰러스트', '카프 레이즈', // i18n-ignore
  '바이셉 컬', '해머 컬', '트라이셉 익스텐션', '케이블 푸시다운', '사이드 레터럴 레이즈', '페이스 풀', '리어 델트 플라이', // i18n-ignore
  '플랭크', '행잉 레그 레이즈', '앱 롤아웃', '굿모닝', '백 익스텐션', // i18n-ignore
  '파워 클린', '클린 앤 저크', '스내치', // i18n-ignore
];

/// 화면 언어에 맞춘 종목 목록
List<String> get _exerciseCatalog => [for (final n in _exerciseCatalogKo) tr(n)];

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\s'), '');

/// 코치 > 프로그램 작성/편집
/// 구조: 주차(W1, W2…) → 운동 요일(월·수·금 등) → 종목 카드
class ProgramEditorScreen extends StatefulWidget {
  const ProgramEditorScreen({
    super.key,
    this.programId,
    required this.athleteId,
    required this.athleteName,
  });

  /// null이면 새 프로그램
  final String? programId;
  final String athleteId;
  final String athleteName;

  @override
  State<ProgramEditorScreen> createState() => _ProgramEditorScreenState();
}

class _ProgramEditorScreenState extends State<ProgramEditorScreen> {
  Program? _program;
  Object? _loadError;
  bool _saving = false;
  bool _dirty = false;
  int _week = 1;
  int _day = 1;
  int _weekCount = 1;

  /// PC 화면 (넓은 화면에서 3단: 주차·요일 | 종목 편집 | 애슬릿 정보)
  bool _pcMode = true;

  /// PC 표 화면에서 카드로 펼쳐 둔 종목
  final Set<ProgramExercise> _expanded = {};
  static const _pcKey = 'editor_pc_mode';
  final List<String> _deletedExerciseIds = [];
  bool _importing = false;

  /// 코칭이 종료됐으면 false (읽기 전용)
  bool _canEdit = true;

  /// 애슬릿 기록이 있는 종목 id (삭제 잠금)
  Set<String> _recorded = {};

  // 애슬릿 데이터 (요약 카드 · %1RM 자동 계산 · 지난주 기록)
  AthleteBody? _body;
  List<PerfRecord> _latestPerf = [];
  RpeGap? _rpe;
  Map<String, Map<int, SetLog>> _logs = {};
  bool _summaryOpen = true;

  /// 종목 자동완성 목록 (내가 쓴 이름 + 기본 목록)
  List<String> _nameOptions = List.of(_exerciseCatalog);

  bool _isRecorded(ProgramExercise e) => e.id != null && _recorded.contains(e.id);
  bool _dayRecorded(ProgramDay d) => d.exercises.any(_isRecorded);

  @override
  void initState() {
    super.initState();
    _load();
    SharedPreferences.getInstance().then((prefs) {
      final v = prefs.getBool(_pcKey);
      if (v != null && mounted) setState(() => _pcMode = v);
    }).catchError((_) {});
  }

  void _setPcMode(bool v) {
    setState(() => _pcMode = v);
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool(_pcKey, v))
        .catchError((_) => false);
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final Program p;
      if (widget.programId == null) {
        p = Program(
          coachId: Supabase.instance.client.auth.currentUser!.id,
          athleteId: widget.athleteId,
          athleteName: widget.athleteName,
        );
      } else {
        p = await ProgramService.fetch(widget.programId!);
        _canEdit = await ProgramService.canEdit(widget.programId!);
        _recorded = await ProgramService.recordedExerciseIds(widget.programId!);
      }
      if (!mounted) return;
      setState(() {
        _program = p;
        _weekCount = p.weekCount;
        _day = p.trainingDays.first;
      });
      _loadExtras(p);
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// 부가 정보: 실패해도 편집은 가능하게 하나씩 조용히 불러옴
  Future<void> _loadExtras(Program p) async {
    final id = widget.athleteId;
    try {
      final b = await BodyService.body(id);
      if (mounted) setState(() => _body = b);
    } catch (_) {}
    try {
      final perf = await BodyService.perf(id);
      if (mounted) setState(() => _latestPerf = latestPerf(perf));
    } catch (_) {}
    try {
      final r = await BodyService.rpeGap(id);
      if (mounted) setState(() => _rpe = r);
    } catch (_) {}
    try {
      final ids = [
        for (final d in p.days)
          for (final e in d.exercises)
            if (e.id != null) e.id!
      ];
      final logs = await LogService.setLogs(ids);
      if (mounted) setState(() => _logs = logs);
    } catch (_) {}
    try {
      final used = await ProgramService.myExerciseNames();
      final seen = <String>{};
      final merged = <String>[];
      for (final n in [...used, ..._exerciseCatalog]) {
        if (seen.add(_norm(n))) merged.add(n);
      }
      if (mounted) setState(() => _nameOptions = merged);
    } catch (_) {}
  }

  void _touch(VoidCallback change) {
    setState(() {
      change();
      _dirty = true;
    });
  }

  ProgramDay get _currentDay => _program!.dayOf(_week, _day);

  // ───────── 1RM · 지난주 기록 ─────────

  PerfRecord? _oneRmRecord(String name) => oneRmFor(name, _latestPerf);

  /// %1RM → 무게 (1RM 기록이 없으면 null)
  double? _weightFromPct(String name, double? pct) {
    final r = _oneRmRecord(name);
    if (r == null || pct == null) return null;
    return Units.plate(r.valueKg * pct / 100);
  }

  /// 처방 → 무게: %1RM이 있으면 %로, 없으면 횟수 + RPE로 (RPE 차트)
  double? _weightFor(String name, double? pct, String reps, double? rpe) =>
      _weightFromPct(name, effectivePercent(pct, reps, rpe));

  /// 지난주 같은 종목의 실제 기록 한 줄 (없으면 null)
  String? _lastWeekText(ProgramExercise e) {
    if (_week <= 1 || e.name.trim().isEmpty) return null;
    final p = _program!;
    final prevDays = p.days.where((d) => d.week == _week - 1).toList()
      ..sort((a, b) => (a.day == _day ? 0 : 1).compareTo(b.day == _day ? 0 : 1));
    for (final d in prevDays) {
      for (final pe in d.exercises) {
        if (_norm(pe.name) != _norm(e.name)) continue;
        final logs = (pe.id == null ? null : _logs[pe.id])?.values.toList() ?? [];
        logs.sort((a, b) => a.setNo.compareTo(b.setNo));
        final done = logs.where((l) => l.weight != null || l.reps != null).toList();
        final when = 'W${d.week} ${weekdayName(d.day)}';
        if (done.isEmpty) {
          return tr('지난주({0}) 계획: {1} · 기록 없음', [when, pe.summary.isEmpty ? '-' : pe.summary]);
        }
        final sets = done
            .map((l) => '${l.weight != null ? fmtNum(Units.disp(l.weight)) : '?'}×${l.reps ?? '?'}')
            .join(' · ');
        final rpes = done.map((l) => l.rpe).whereType<double>().toList();
        final rpe = rpes.isEmpty ? '' : ' @${fmtNum(rpes.reduce((a, b) => a > b ? a : b))}';
        return tr('지난주({0}) 실제: {1}{2}', [when, sets, rpe]);
      }
    }
    return null;
  }

  /// %1RM이 있는 종목의 무게를 1RM으로 다시 계산. 바뀐 개수
  int _recalcWeights(Iterable<ProgramDay> days) {
    var n = 0;
    for (final d in days) {
      for (final e in d.exercises) {
        if (e.perSet) {
          for (final s in e.setPlan) {
            final w = _weightFor(e.name, s.percent1rm, s.reps, effectiveRpe(s.rpe, s.rir));
            if (w != null && w != s.weightKg) {
              s.weightKg = w;
              n++;
            }
          }
        } else {
          final w = _weightFor(e.name, e.percent1rm, e.reps, effectiveRpe(e.rpe, e.rir));
          if (w != null && w != e.weightKg) {
            e.weightKg = w;
            n++;
          }
        }
      }
    }
    return n;
  }

  void _recalcMenu() async {
    final p = _program!;
    final scope = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeIn(child: ListTile(
              title: Text(tr('1RM으로 무게 다시 계산'), style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(tr('%1RM(또는 횟수 + RPE)이 적힌 종목의 무게를 애슬릿의 최신 1RM으로 채워요 ({0} 단위).', [Units.plateStep])),
            )),
            FadeIn(child: ListTile(
              leading: Icon(Icons.today_rounded, color: AppColors.neon),
              title: Text(tr('W{0} {1}요일만', [_week, weekdayName(_day)])),
              onTap: () => Navigator.pop(ctx, 'day'),
            )),
            FadeIn(child: ListTile(
              leading: Icon(Icons.date_range_rounded, color: AppColors.neon),
              title: Text(tr('W{0} 전체', [_week])),
              onTap: () => Navigator.pop(ctx, 'week'),
            )),
            FadeIn(child: ListTile(
              leading: Icon(Icons.all_inclusive_rounded, color: AppColors.neon),
              title: Text(tr('프로그램 전체')),
              onTap: () => Navigator.pop(ctx, 'all'),
            )),
          ],
        ),
      ),
    );
    if (scope == null || !mounted) return;
    if (_latestPerf.isEmpty) {
      showMessage(context, tr('{0}님의 1RM 기록이 없어요. 애슬릿이 "내 신체 정보 · 운동 기록"에서 입력하면 쓸 수 있어요.', [widget.athleteName]));
      return;
    }
    late int n;
    _touch(() {
      final days = switch (scope) {
        'day' => [_currentDay],
        'week' => p.days.where((d) => d.week == _week).toList(),
        _ => p.days,
      };
      n = _recalcWeights(days);
    });
    showMessage(context, n == 0 ? tr('바꿀 무게가 없어요. (%1RM 또는 횟수+RPE, 그리고 1RM 기록이 있어야 해요)') : tr('무게 {0}곳을 1RM 기준으로 바꿨어요.', [n]));
  }

  /// RPE 차트 표: 횟수 × RPE → 1RM 대비 %
  void _showRpeChart() {
    const rpes = [10.0, 9.5, 9.0, 8.5, 8.0, 7.5, 7.0, 6.5];
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('RPE 차트 (1RM 대비 %)')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('%1RM 칸을 비우고 횟수 + RPE만 적으면 이 표로 무게를 계산해요.\n예) 5회 @RPE 8 → 81.1% → 1RM 175kg이면 142.5kg'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Table(
                    defaultColumnWidth: const FixedColumnWidth(50),
                    border: TableBorder.all(color: AppColors.textMuted.withValues(alpha: 0.25)),
                    children: [
                      TableRow(
                        decoration: BoxDecoration(color: AppColors.bg),
                        children: [
                          _Cell(tr('회\\RPE'), bold: true),
                          for (final r in rpes) _Cell(fmtNum(r), bold: true, color: AppColors.neon),
                        ],
                      ),
                      for (var reps = 1; reps <= 12; reps++)
                        TableRow(children: [
                          _Cell(tr('{0}회', [reps]), bold: true),
                          for (final r in rpes) _Cell(fmtNum(rpePercent(reps, r))),
                        ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('닫기')))],
      ),
    );
  }

  // ───────── 주차 ─────────

  void _addWeek() {
    _touch(() {
      _weekCount++;
      _week = _weekCount;
    });
  }

  /// 지금 주차를 복사해 새 주차 만들기 (+ 점진적 증량)
  Future<void> _copyWeek() async {
    final opt = await showDialog<_CopyOptions>(
      context: context,
      builder: (_) => _CopyWeekDialog(fromWeek: _week, hasOneRm: _latestPerf.isNotEmpty),
    );
    if (opt == null || !mounted) return;
    final p = _program!;
    final from = _week;
    _touch(() {
      var src = from;
      for (var k = 0; k < opt.count; k++) {
        _weekCount++;
        final to = _weekCount;
        for (final d in p.days.where((d) => d.week == src).toList()) {
          if (d.isEmpty) continue;
          final nd = p.dayOf(to, d.day);
          nd.title = d.title;
          nd.exercises = d.exercises.map((e) => _progressed(e.copy(), opt)).toList();
        }
        src = to;
      }
      _week = _weekCount;
    });
    final what = [
      if (opt.weightInc != 0) tr('무게 {0}{1}', [opt.weightInc > 0 ? '+' : '', '${fmtNum(opt.weightInc)}${Units.w}']),
      if (opt.pctInc != 0) '%1RM ${opt.pctInc > 0 ? '+' : ''}${fmtNum(opt.pctInc)}%',
      if (opt.rpeInc != 0) 'RPE ${opt.rpeInc > 0 ? '+' : ''}${fmtNum(opt.rpeInc)}',
    ].join(', ');
    showMessage(context,
        tr('W{0}을 복사해 {1}주를 만들었어요{2}.', [from, opt.count, what.isEmpty ? '' : tr(' ({0}씩)', [what])]));
  }

  ProgramExercise _progressed(ProgramExercise e, _CopyOptions o) {
    double? addW(double? w) => w == null || o.weightInc == 0
        ? w
        : Units.isLb
            ? Units.toKg(Units.disp(w)! + o.weightInc)
            : roundToPlate(w + o.weightInc, step: 0.5);
    double? addP(double? v) => v == null || o.pctInc == 0 ? v : v + o.pctInc;
    double? addR(double? v) => v == null || o.rpeInc == 0 ? v : (v + o.rpeInc).clamp(1, 10).toDouble();
    if (e.perSet) {
      for (final s in e.setPlan) {
        s.weightKg = addW(s.weightKg);
        s.percent1rm = addP(s.percent1rm);
        s.rpe = addR(s.rpe);
        if (o.recalc) s.weightKg = _weightFor(e.name, s.percent1rm, s.reps, effectiveRpe(s.rpe, s.rir)) ?? s.weightKg;
      }
    } else {
      e.weightKg = addW(e.weightKg);
      e.percent1rm = addP(e.percent1rm);
      e.rpe = addR(e.rpe);
      if (o.recalc) e.weightKg = _weightFor(e.name, e.percent1rm, e.reps, effectiveRpe(e.rpe, e.rir)) ?? e.weightKg;
    }
    return e;
  }

  void _deleteWeek() {
    final p = _program!;
    if (_weekCount <= 1) {
      showMessage(context, tr('마지막 주차는 지울 수 없어요.'));
      return;
    }
    final target = _week;
    if (p.days.any((d) => d.week >= target && _dayRecorded(d))) {
      showMessage(context,
          tr('W{0} 이후에 애슬릿 기록이 있는 날이 있어서 주차를 지울 수 없어요. 종목 내용을 수정해 주세요.', [target]));
      return;
    }
    _touch(() {
      // 지울 주차의 종목은 DB 삭제 목록에 추가, 일차는 비워서 저장 시 삭제
      for (final d in p.days.where((d) => d.week == target)) {
        for (final e in d.exercises) {
          if (e.id != null) _deletedExerciseIds.add(e.id!);
        }
        d.exercises.clear();
        d.title = '';
      }
      // 뒤 주차를 한 칸씩 앞으로 → 저장 순서 꼬임 방지를 위해 새 일차로 다시 만듦
      final later = p.days.where((d) => d.week > target && !d.isEmpty).toList()
        ..sort((a, b) => a.week != b.week
            ? a.week.compareTo(b.week)
            : a.day.compareTo(b.day));
      for (final d in later) {
        final moved = ProgramDay(
          week: d.week - 1,
          day: d.day,
          title: d.title,
          exercises: d.exercises.map((e) => e.copy()).toList(),
        );
        for (final e in d.exercises) {
          if (e.id != null) _deletedExerciseIds.add(e.id!);
        }
        d.exercises.clear();
        d.title = '';
        final existing = p.findDay(moved.week, moved.day);
        if (existing != null) {
          existing.title = moved.title;
          existing.exercises = moved.exercises;
        } else {
          p.days.add(moved);
        }
      }
      _weekCount--;
      if (_week > _weekCount) _week = _weekCount;
    });
  }

  // ───────── 운동 요일 ─────────

  Future<void> _toggleTrainingDay(int day) async {
    final p = _program!;
    final on = p.isTrainingDay(day);
    if (!on) {
      _touch(() => p.trainingDays = ([...p.trainingDays, day]..sort()));
      return;
    }
    if (p.trainingDays.length == 1) {
      showMessage(context, tr('운동 요일은 최소 1일이어야 해요.'));
      return;
    }
    // 이 요일에 이미 종목이 있으면 확인 후 삭제
    final used = p.days.where((d) => d.day == day && !d.isEmpty).toList();
    if (used.any(_dayRecorded)) {
      showMessage(context,
          tr('{0}요일에 애슬릿 기록이 있어서 운동 요일에서 뺄 수 없어요.', [weekdayName(day)]));
      return;
    }
    if (used.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('{0}요일 빼기', [weekdayName(day)])),
          content: Text(tr('{0}요일에 작성한 운동이 {1}에 있어요.\n요일을 빼면 이 운동들이 삭제돼요. 계속할까요?', [weekdayName(day), used.map((d) => 'W${d.week}').join(', ')])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('취소'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('빼기'))),
          ],
        ),
      );
      if (ok != true) return;
    }
    _touch(() {
      for (final d in used) {
        for (final e in d.exercises) {
          if (e.id != null) _deletedExerciseIds.add(e.id!);
        }
        d.exercises.clear();
        d.title = '';
      }
      p.trainingDays = p.trainingDays.where((d) => d != day).toList();
      if (_day == day) _day = p.trainingDays.first;
    });
  }

  // ───────── 종목 ─────────

  void _addExercise() {
    _touch(() => _currentDay.exercises.add(ProgramExercise()));
  }

  void _removeExercise(ProgramExercise e) {
    if (_isRecorded(e)) {
      showMessage(context, tr('애슬릿 기록이 있는 종목은 지울 수 없어요. (내용 수정은 가능해요)'));
      return;
    }
    _touch(() {
      final list = _currentDay.exercises;
      final i = list.indexOf(e);
      list.remove(e);
      // 묶음의 첫 종목을 지우면 다음 종목이 묶음의 시작이 됨
      if (i == 0 && list.isNotEmpty) list.first.superset = false;
      if (e.id != null) _deletedExerciseIds.add(e.id!);
    });
  }

  void _duplicate(ProgramExercise e) {
    _touch(() {
      final list = _currentDay.exercises;
      list.insert(list.indexOf(e) + 1, e.copy()..superset = false);
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    _touch(() {
      final list = _currentDay.exercises;
      if (newIndex > oldIndex) newIndex--;
      final e = list.removeAt(oldIndex);
      list.insert(newIndex, e);
      if (list.isNotEmpty) list.first.superset = false;
    });
  }

  void _toggleSuperset(ProgramExercise e) {
    final list = _currentDay.exercises;
    if (list.indexOf(e) == 0) {
      showMessage(context, tr('첫 종목은 아래 종목에서 "위 종목과 묶기"를 눌러 주세요.'));
      return;
    }
    _touch(() => e.superset = !e.superset);
  }

  // ───────── 템플릿 ─────────

  Future<void> _saveTemplate() async {
    final p = _program!;
    if (p.days.every((d) => d.isEmpty)) {
      showMessage(context, tr('종목이 없어서 템플릿으로 저장할 게 없어요.'));
      return;
    }
    final c = TextEditingController(text: p.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('템플릿으로 저장')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: c,
                autofocus: true,
                maxLength: 80,
                decoration: InputDecoration(labelText: tr('템플릿 이름'), hintText: tr('예) 4주 근력 블록 (중급)')),
              ),
              Text(
                tr('{0}주 · 주 {1}일 · 종목 {2}개를 저장해요.\n다른 애슬릿의 새 프로그램에서 "템플릿 불러오기"로 바로 쓸 수 있어요.', [_weekCount, p.trainingDays.length, p.days.fold<int>(0, (n, d) => n + d.exercises.length)]),
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('취소'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('저장'))),
        ],
      ),
    );
    c.dispose();
    if (title == null || !mounted) return;
    if (title.trim().isEmpty) {
      showMessage(context, tr('템플릿 이름을 적어 주세요.'));
      return;
    }
    try {
      await TemplateService.saveFrom(p, title, weekCount: _weekCount);
      if (mounted) showMessage(context, tr('"{0}" 템플릿을 저장했어요.', [title.trim()]));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _loadTemplate() async {
    final t = await showModalBottomSheet<ProgramTemplate>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => const _TemplatePicker(),
    );
    if (t == null || !mounted) return;
    final p = _program!;
    final hasExisting = p.days.any((d) => !d.isEmpty);
    final hasPct = t.days.any((d) => d.exercises.any((e) =>
        effectivePercent(e.percent1rm, e.reps, effectiveRpe(e.rpe, e.rir)) != null ||
        e.setPlan.any((s) => effectivePercent(s.percent1rm, s.reps, effectiveRpe(s.rpe, s.rir)) != null)));
    var recalc = hasPct && _latestPerf.isNotEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('"{0}" 불러오기', [t.title])),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('{0}주 · 주 {1}일 ({2}) · 종목 {3}개', [t.weekCount, t.trainingDays.length, t.trainingDays.map(weekdayName).join('·'), t.exerciseCount]),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                if (hasExisting) ...[
                  const SizedBox(height: 8),
                  Text(tr('⚠ 지금 작성 중인 내용은 템플릿 내용으로 바뀌어요. (애슬릿 기록이 있는 날은 그대로 둬요)'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
                ],
                if (hasPct)
                  FadeIn(child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: recalc,
                    onChanged: _latestPerf.isEmpty ? null : (v) => setLocal(() => recalc = v ?? false),
                    title: Text(tr('{0}님 1RM으로 무게 다시 계산', [widget.athleteName])),
                    subtitle: Text(_latestPerf.isEmpty ? tr('이 애슬릿은 아직 1RM 기록이 없어요') : tr('%1RM 또는 횟수+RPE가 적힌 종목만 바뀌어요'),
                        style: const TextStyle(fontSize: 12)),
                  )),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('불러오기'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final skipped = _applyDays(t.days, t.trainingDays, t.weekCount);
    if (p.title.trim().isEmpty) p.title = t.title;
    if (p.notes.trim().isEmpty) p.notes = t.notes;
    var n = 0;
    if (recalc) _touch(() => n = _recalcWeights(p.days));
    setState(() => _formKey++); // 제목·메모 입력칸 다시 그리기
    showMessage(
        context,
        tr('템플릿을 불러왔어요.{0}{1} 확인한 뒤 저장을 눌러 주세요.', [n > 0 ? tr(' 무게 {0}곳을 1RM으로 계산했어요.', [n]) : '', skipped > 0 ? tr(' 기록이 있는 {0}일은 그대로 뒀어요.', [skipped]) : '']));
  }

  /// 제목·메모 입력칸을 새 값으로 다시 그릴 때 올림
  int _formKey = 0;

  // ───────── 시트 불러오기 ─────────

  Future<void> _importSheet() async {
    final source = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeIn(child: ListTile(
              title: Text(tr('시트에서 프로그램 불러오기'),
                  style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(tr('주차·요일·종목·세트·횟수… 양식대로 작성한 시트를 불러와요.')),
            )),
            FadeIn(child: ListTile(
              leading:
                  Icon(Icons.download_rounded, color: AppColors.neon),
              title: Text(tr('양식 받기 (처음이라면 여기부터)')),
              subtitle: Text(tr('예시가 들어 있는 엑셀 양식을 저장해요')),
              onTap: () => Navigator.pop(ctx, 'template'),
            )),
            const Divider(height: 1),
            FadeIn(child: ListTile(
              leading: Icon(Icons.link_rounded, color: AppColors.neon),
              title: Text(tr('구글 시트 링크로 불러오기')),
              subtitle: Text(tr('공유: "링크가 있는 모든 사용자"(뷰어)')),
              onTap: () => Navigator.pop(ctx, 'link'),
            )),
            FadeIn(child: ListTile(
              leading:
                  Icon(Icons.upload_file_rounded, color: AppColors.neon),
              title: Text(tr('파일 선택 (xlsx · csv)')),
              subtitle: Text(tr('엑셀 파일 또는 구글 시트에서 다운로드한 파일')),
              onTap: () => Navigator.pop(ctx, 'file'),
            )),
            FadeIn(child: ListTile(
              leading: const Icon(Icons.help_outline_rounded),
              title: Text(tr('양식 작성 방법')),
              onTap: () => Navigator.pop(ctx, 'help'),
            )),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    if (source == 'help') {
      _showSheetHelp();
      return;
    }
    if (source == 'template') {
      await _downloadTemplate();
      return;
    }

    List<List<String>>? rows;
    try {
      if (source == 'link') {
        final url = await _askSheetLink();
        if (url == null || url.trim().isEmpty) return;
        setState(() => _importing = true);
        rows = await SheetImport.fetchGoogleSheet(url);
      } else {
        // file_picker 13.x: FilePicker.pickFiles(...) → List<PlatformFile> (취소하면 빈 목록)
        final picked = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['xlsx', 'csv'],
        );
        if (picked.isEmpty) return;
        final file = picked.first;
        setState(() => _importing = true);
        final bytes = await file.readAsBytes();
        rows = SheetImport.fromFile(file.name, bytes);
      }
    } catch (e) {
      if (mounted) {
        showMessage(context,
            e is SheetException ? e.message : tr('불러오지 못했어요: {0}', [e]));
      }
      return;
    } finally {
      if (mounted) setState(() => _importing = false);
    }

    if (rows == null) return;
    final result = SheetImport.importRows(rows);
    if (!mounted) return;
    final ok = await _showImportPreview(result);
    if (ok == true) _applyImport(result);
  }

  static const _templateAsset =
      'assets/templates/unlimited_fit_program_template.xlsx';

  /// 앱에 들어 있는 양식 파일을 원하는 위치에 저장
  Future<void> _downloadTemplate() async {
    try {
      final data = await rootBundle.load(_templateAsset);
      final saved = await FilePicker.saveFile(
        dialogTitle: tr('프로그램 양식 저장'),
        fileName: tr('언리미티드핏_프로그램_양식.xlsx'),
        bytes: data.buffer.asUint8List(),
      );
      if (saved == null || !mounted) return; // 취소
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('양식을 저장했어요')),
          content: Text(
            tr('1. 저장한 엑셀 파일을 열어 "프로그램" 시트의 회색 예시를 지우고 작성해요.\n   (작성 방법은 "작성 방법" 시트에 있어요)\n2. 다 쓰면 여기서 "시트 불러오기 → 파일 선택"으로 불러와요.\n\n구글 시트로 쓰고 싶다면: 이 파일을 구글 드라이브에 올려 구글 시트로 열고, 공유를 "링크가 있는 모든 사용자"(뷰어)로 바꾼 뒤 "구글 시트 링크로 불러오기"를 쓰면 돼요.'),
          ),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx), child: Text(tr('확인'))),
          ],
        ),
      );
    } catch (e) {
      if (mounted) showMessage(context, tr('양식을 저장하지 못했어요: {0}', [e]));
    }
  }

  Future<String?> _askSheetLink() async {
    final c = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('구글 시트 링크')),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: c,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'https://docs.google.com/spreadsheets/d/…',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                tr('구글 시트 → 오른쪽 위 공유 → 일반 액세스를\n"링크가 있는 모든 사용자"(뷰어)로 바꾸고 링크를 복사해 주세요.\n여러 탭이 있으면 불러올 탭을 연 상태에서 주소를 복사하세요.'),
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('취소'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text),
              child: Text(tr('불러오기'))),
        ],
      ),
    );
    c.dispose();
    return url;
  }

  Future<bool?> _showImportPreview(SheetImportResult r) {
    final ok = r.days.isNotEmpty;
    final p = _program!;
    final hasExisting = p.days.any((d) => !d.isEmpty);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ok ? tr('불러오기 미리보기') : tr('불러올 내용이 없어요')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ok) ...[
                  Text(
                    tr('{0}주 · 주 {1}일 ({2}) · 종목 {3}개', [r.weekCount, r.trainingDays.length, r.trainingDays.map(weekdayName).join('·'), r.exerciseCount]),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  for (final d in r.days.take(8))
                    Text(
                      'W${d.week} ${weekdayName(d.day)}'
                      '${d.title.isNotEmpty ? ' ${d.title}' : ''}: '
                      '${d.exercises.map((e) => e.name).join(', ')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.neonSoft),
                    ),
                  if (r.days.length > 8)
                    Text(tr('… 외 {0}일', [r.days.length - 8]),
                        style: TextStyle(color: AppColors.textMuted)),
                ],
                if (r.errors.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                      ok
                          ? tr('아래 줄은 건너뛰어요 ({0}건)', [r.errors.length])
                          : tr('확인해 주세요'),
                      style: TextStyle(
                          color: AppColors.danger,
                          fontWeight: FontWeight.w700)),
                  for (final e in r.errors.take(10))
                    Text('• $e', style: const TextStyle(fontSize: 13)),
                  if (r.errors.length > 10)
                    Text(tr('… 외 {0}건', [r.errors.length - 10]),
                        style: const TextStyle(fontSize: 13)),
                ],
                if (ok && hasExisting) ...[
                  const SizedBox(height: 12),
                  Text(
                    tr('⚠ 지금 편집 중인 프로그램 내용(종목·요일)은 시트 내용으로 바뀌어요.\n단, 애슬릿 기록이 있는 날은 지워지지 않고 그대로 남아요.'),
                    style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ok ? tr('취소') : tr('닫기'))),
          if (ok)
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('불러오기'))),
        ],
      ),
    );
  }

  void _applyImport(SheetImportResult r) {
    final skipped = _applyDays(r.days, r.trainingDays, r.weekCount);
    showMessage(
        context,
        tr('불러왔어요 (종목 {0}개).{1} 확인한 뒤 오른쪽 위 저장을 눌러 주세요.', [r.exerciseCount, skipped > 0 ? tr(' 기록이 있는 {0}일은 그대로 뒀어요.', [skipped]) : '']));
  }

  /// 시트·템플릿 내용으로 바꾸기. 애슬릿 기록이 있는 날은 그대로 둠. 건너뛴 날 수를 돌려줌
  int _applyDays(List<ProgramDay> days, List<int> trainingDays, int weekCount) {
    final p = _program!;
    final kept = p.days.where(_dayRecorded).toList();
    final keptKeys = {for (final d in kept) '${d.week}-${d.day}'};
    var skipped = 0;
    _touch(() {
      for (final d in p.days) {
        if (keptKeys.contains('${d.week}-${d.day}')) continue;
        for (final e in d.exercises) {
          if (e.id != null) _deletedExerciseIds.add(e.id!);
        }
        d.exercises = [];
        d.title = '';
      }
      for (final nd in days) {
        if (keptKeys.contains('${nd.week}-${nd.day}')) {
          skipped++;
          continue;
        }
        final d = p.dayOf(nd.week, nd.day);
        d.title = nd.title;
        d.exercises = nd.exercises.map((e) => e.copy()).toList();
      }
      p.trainingDays = {...trainingDays, ...kept.map((d) => d.day)}.toList()..sort();
      final keptMaxWeek = kept.fold<int>(0, (m, d) => d.week > m ? d.week : m);
      final maxDayWeek = days.fold<int>(0, (m, d) => d.week > m ? d.week : m);
      _weekCount = [weekCount, keptMaxWeek, maxDayWeek, 1].reduce((a, b) => a > b ? a : b);
      _week = 1;
      _day = p.trainingDays.first;
    });
    return skipped;
  }

  void _showSheetHelp() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('시트 양식')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Text(
              tr('제목 줄: 주차 | 요일 | 일차 이름 | 순서 | 종목 | 세트 | 횟수 | 무게(kg) | %1RM | RPE | RIR | 휴식(초) | 템포 | 방식 | 시간 | 라운드 | 거리(m) | 칼로리 | 높이(cm) | 메모\n\n• 한 줄에 종목 하나\n• RIR부터 높이까지는 추가 지표 (선택): 값을 적은 종목에만 그 지표가 켜져요\n• 방식: AMRAP / EMOM / For Time · 시간: 10:00, 12분, 90초 (숫자만 쓰면 분)\n• 주차·요일·일차 이름은 바뀔 때만 적어도 돼요 (빈칸은 윗줄을 따라가요)\n• 요일: 월~일 (월요일, Mon, 1~7도 가능) → 앱의 운동 요일로 자동 설정\n• 횟수: 5, 8-10, 최대 처럼 자유롭게\n• %1RM: 75% / 0.75 / 75 모두 가능\n• 휴식: 180 / 3분 / 1분30초 / 2:30 모두 가능\n• 꼭 필요한 열: 주차, 요일, 종목 (나머지는 없어도 돼요)\n• 열 순서는 달라도 괜찮아요\n\n구글 시트로 쓰려면: 양식 xlsx 파일을 구글 드라이브에 올려 구글 시트로 열고, 공유를 "링크가 있는 모든 사용자"(뷰어)로 바꾼 뒤 링크를 붙여 넣으세요.'),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _downloadTemplate();
            },
            icon: const Icon(Icons.download_rounded),
            label: Text(tr('양식 받기')),
          ),
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('확인'))),
        ],
      ),
    );
  }

  // ───────── 저장 ─────────

  Future<void> _save() async {
    final p = _program!;
    if (p.title.trim().isEmpty) {
      showMessage(context, tr('프로그램 이름을 입력해 주세요.'));
      return;
    }
    for (final d in p.days) {
      for (final e in d.exercises) {
        if (e.name.trim().isEmpty) {
          setState(() {
            _week = d.week;
            _day = d.day;
          });
          showMessage(context,
              tr('W{0} {1}요일에 종목 이름이 비어 있어요.', [d.week, weekdayName(d.day)]));
          return;
        }
      }
    }

    setState(() => _saving = true);
    try {
      await ProgramService.save(p,
          deletedExerciseIds: List.of(_deletedExerciseIds));
      _deletedExerciseIds.clear();
      if (!mounted) return;
      setState(() => _dirty = false);
      showMessage(context, tr('저장했어요. {0}님 앱에 바로 보여요.', [widget.athleteName]));
    } catch (e) {
      if (mounted) showMessage(context, tr('저장하지 못했어요: {0}', [friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteProgram() async {
    final p = _program!;
    if (p.id == null) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('프로그램 삭제')),
        content: Text(tr('"{0}"을(를) 삭제할까요?\n애슬릿의 운동 기록도 함께 지워져요.', [p.title])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('삭제'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ProgramService.delete(p.id!);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _pickDate() async {
    final p = _program!;
    final picked = await showDatePicker(
      context: context,
      initialDate: p.startDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) _touch(() => p.startDate = picked);
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('저장하지 않은 변경 사항')),
        content: Text(tr('저장하지 않고 나갈까요?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('계속 편집'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('나가기'))),
        ],
      ),
    );
    return leave == true;
  }

  // ───────── 화면 ─────────

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) {
      return Scaffold(
          appBar: AppBar(),
          body: ErrorRetry(error: _loadError!, onRetry: _load));
    }
    final p = _program;
    if (p == null) {
      return const Scaffold(body: LoadingView(rows: 6));
    }

    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final pc = wide && _pcMode;

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.title.trim().isEmpty ? tr('새 프로그램') : p.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Text(tr('{0} 애슬릿', [widget.athleteName]),
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ],
          ),
          actions: [
            // PC 화면 켜기/끄기 (넓은 화면에서만)
            if (wide)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.desktop_windows_rounded, size: 18, color: AppColors.textMuted),
                    const SizedBox(width: 6),
                    Text(tr('PC 화면'), style: const TextStyle(fontSize: 13)),
                    Switch(value: _pcMode, onChanged: _setPcMode),
                  ],
                ),
              ),
            PopupMenuButton<String>(
              tooltip: tr('더보기'),
              enabled: _canEdit,
              onSelected: (v) {
                switch (v) {
                  case 'tpl_load':
                    _loadTemplate();
                  case 'tpl_save':
                    _saveTemplate();
                  case 'sheet':
                    _importSheet();
                  case 'recalc':
                    _recalcMenu();
                  case 'rpechart':
                    _showRpeChart();
                  case 'delete':
                    _deleteProgram();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'tpl_load', child: _MenuRow(Icons.folder_open_rounded, tr('템플릿 불러오기'))),
                PopupMenuItem(value: 'tpl_save', child: _MenuRow(Icons.bookmark_add_rounded, tr('템플릿으로 저장'))),
                PopupMenuItem(value: 'sheet', child: _MenuRow(Icons.table_view_rounded, tr('엑셀·구글 시트 불러오기'))),
                PopupMenuItem(value: 'recalc', child: _MenuRow(Icons.calculate_rounded, tr('1RM으로 무게 다시 계산'))),
                PopupMenuItem(value: 'rpechart', child: _MenuRow(Icons.grid_on_rounded, tr('RPE 차트 보기'))),
                PopupMenuDivider(),
                PopupMenuItem(value: 'delete', child: _MenuRow(Icons.delete_outline_rounded, tr('프로그램 삭제'), danger: true)),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12, left: 4),
              child: FilledButton.icon(
                onPressed: (_saving || !_canEdit) ? null : _save,
                icon: const Icon(Icons.save_rounded, size: 18),
                label: Text(_dirty ? tr('저장 *') : tr('저장')),
              ),
            ),
          ],
        ),
        body: pc ? _pcBody(p) : ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 48),
          children: [
            MaxWidth(
              width: 860,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_canEdit)
                    _notice(tr('🔒 종료된 코칭의 프로그램이라 읽기 전용이에요. (수정·저장 불가)')),
                  if (_importing)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: LinearProgressIndicator(),
                    ),
                  _athleteSummary(),
                  const SizedBox(height: 10),
                  _headerCard(p),
                  if (p.days.every((d) => d.isEmpty) && _canEdit) ...[
                    const SizedBox(height: 10),
                    _quickStart(),
                  ],
                  const SizedBox(height: 14),
                  _weekBar(p),
                  const SizedBox(height: 10),
                  _dayBar(p),
                  const SizedBox(height: 10),
                  _dayEditor(p),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// PC 화면: 왼쪽 프로그램·주차·요일 | 가운데 종목 편집 | 오른쪽 애슬릿 정보
  Widget _pcBody(Program p) {
    final divider = VerticalDivider(width: 1, thickness: 1, color: AppColors.line);
    // 화면이 아주 넓을 때만 오른쪽 애슬릿 정보 칸 (아니면 가운데 위에 요약)
    final showRight = MediaQuery.sizeOf(context).width >= 1500;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 320,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 48),
            children: [
              if (!_canEdit)
                _notice(tr('🔒 종료된 코칭의 프로그램이라 읽기 전용이에요. (수정·저장 불가)')),
              if (_importing)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(),
                ),
              _headerCard(p),
              if (p.days.every((d) => d.isEmpty) && _canEdit) ...[
                const SizedBox(height: 10),
                _quickStart(),
              ],
              const SizedBox(height: 14),
              _weekBar(p, wrap: true),
              const SizedBox(height: 12),
              _dayBar(p, wrap: true),
            ],
          ),
        ),
        divider,
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 48),
            children: [
              if (!showRight) ...[
                MaxWidth(width: 1200, child: _athleteSummary()),
                const SizedBox(height: 10),
              ],
              MaxWidth(width: 1200, child: _dayEditor(p, table: true)),
            ],
          ),
        ),
        if (showRight) divider,
        if (showRight) SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    Icon(Icons.person_rounded, color: AppColors.neon, size: 20),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(tr('{0} 애슬릿 정보', [widget.athleteName]),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: AthleteInfoView(
                  athleteId: widget.athleteId,
                  athleteName: widget.athleteName,
                  readOnly: !_canEdit,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _notice(String text) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(text, style: TextStyle(color: AppColors.textMuted)),
      );

  /// 맨 위: 애슬릿 요약 (1RM · RPE 경고 · 신체 정보) — 접기 가능
  Widget _athleteSummary() {
    final b = _body;
    final hasAny = (b != null && !b.isEmpty) || _latestPerf.isNotEmpty || _rpe != null;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.neonSoft.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => _summaryOpen = !_summaryOpen),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  NameAvatar(widget.athleteName, radius: 18, userId: widget.athleteId),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.athleteName,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                        Text(
                          b == null || b.summary.isEmpty ? tr('신체 정보 미입력') : b.summary,
                          style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (_rpe != null && _rpe!.enough) ...[
                    RpeGapChip(_rpe!, showLabel: false),
                    const SizedBox(width: 4),
                  ],
                  Icon(_summaryOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: AppColors.textMuted),
                ],
              ),
            ),
          ),
          if (_summaryOpen)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: !hasAny
                  ? Text(
                      tr('애슬릿이 아직 신체 정보·1RM을 입력하지 않았어요.\n1RM이 있으면 %1RM만 적어도 무게가 자동으로 계산돼요.'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 13))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_latestPerf.isNotEmpty)
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final r in _latestPerf)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: AppColors.bg,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text.rich(TextSpan(children: [
                                    TextSpan(text: r.isEstimated ? tr('{0} 예상 ', [r.liftName]) : '${r.liftName} ',
                                        style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                                    TextSpan(text: r.valueLabel,
                                        style: TextStyle(
                                            color: AppColors.neon, fontWeight: FontWeight.w800, fontSize: 13)),
                                  ])),
                                ),
                            ],
                          ),
                        if (_rpe != null && _rpe!.enough) ...[
                          const SizedBox(height: 8),
                          RpeGapChip(_rpe!),
                        ],
                        if (b != null && b.goal.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text('🎯 ${b.goal}', style: const TextStyle(fontSize: 13)),
                        ],
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  /// 빈 프로그램일 때: 빠르게 시작하기
  Widget _quickStart() {
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('빠르게 시작하기'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 4),
          Text(tr('저장해 둔 템플릿이나 엑셀·구글 시트로 한 번에 채울 수 있어요.'),
              style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _loadTemplate,
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(tr('템플릿 불러오기')),
              ),
              OutlinedButton.icon(
                onPressed: _importing ? null : _importSheet,
                icon: const Icon(Icons.table_view_rounded, size: 18),
                label: Text(tr('시트 불러오기')),
              ),
              TextButton.icon(
                onPressed: _downloadTemplate,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(tr('시트 양식 받기')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _headerCard(Program p) {
    return DarkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            key: ValueKey('title-$_formKey'),
            initialValue: p.title,
            enabled: _canEdit,
            decoration: InputDecoration(
              labelText: tr('프로그램 이름'),
              hintText: tr('예) 4주 스트렝스 블록'),
            ),
            onChanged: (v) => _touch(() => p.title = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _canEdit ? _pickDate : null,
                  icon: const Icon(Icons.event_rounded, size: 18),
                  label: Text(tr('시작 {0}', [fmtDate(p.startDate)])),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(tr('{0}주 · 주 {1}일', [_weekCount, p.trainingDays.length]),
                    style: TextStyle(color: AppColors.neon, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(tr('운동 요일'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var d = 1; d <= 7; d++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: d < 7 ? 4 : 0),
                    child: _DayToggle(
                      label: weekdayName(d),
                      on: p.isTrainingDay(d),
                      onTap: _canEdit ? () => _toggleTrainingDay(d) : null,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: ValueKey('notes-$_formKey'),
            initialValue: p.notes,
            enabled: _canEdit,
            maxLines: 2,
            minLines: 1,
            decoration: InputDecoration(
              labelText: tr('전체 메모 (선택)'),
              hintText: tr('예) 8주차는 디로드 / 컨디션 나쁘면 RPE 기준으로 조절'),
            ),
            onChanged: (v) => _touch(() => p.notes = v),
          ),
        ],
      ),
    );
  }

  Widget _weekBar(Program p, {bool wrap = false}) {
    final chips = [
      for (var w = 1; w <= _weekCount; w++)
        Padding(
          padding: EdgeInsets.only(right: wrap ? 0 : 6),
          child: ChoiceChip(
            label: Text('W$w'),
            selected: _week == w,
            showCheckmark: false,
            onSelected: (_) => setState(() => _week = w),
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // PC 화면: 줄바꿈해서 모두 보이게 / 휴대폰: 옆으로 넘기기
        wrap
            ? Wrap(spacing: 6, runSpacing: 6, children: chips)
            : SizedBox(
                height: 40,
                child: ListView(scrollDirection: Axis.horizontal, children: chips),
              ),
        if (_canEdit) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _copyWeek,
                  icon: const Icon(Icons.trending_up_rounded, size: 18),
                  label: Text(tr('W{0} 복사 + 증량', [_week])),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: tr('빈 주 추가'),
                onPressed: _addWeek,
                icon: const Icon(Icons.add_rounded),
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: tr('W{0} 삭제', [_week]),
                onPressed: _deleteWeek,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _dayBar(Program p, {bool wrap = false}) {
    final cards = [
          for (final d in p.trainingDays)
            Builder(builder: (context) {
              final day = p.findDay(_week, d);
              final count = day?.exercises.length ?? 0;
              final date = p.dateOf(_week, d);
              final selected = _day == d;
              final beforeStart = date.isBefore(p.startDate);
              return Padding(
                padding: EdgeInsets.only(right: wrap ? 0 : 6),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setState(() => _day = d),
                  child: Container(
                    width: 86,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.neon : AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: selected ? AppColors.neon : AppColors.textMuted.withValues(alpha: 0.4)),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('${weekdayName(d)} ${fmtMonthDay(date)}',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: selected
                                    ? AppColors.onNeon
                                    : beforeStart
                                        ? AppColors.textMuted
                                        : AppColors.white)),
                        Text(
                          beforeStart
                              ? tr('시작 전')
                              : count == 0
                                  ? tr('비어 있음')
                                  : (day!.title.trim().isNotEmpty ? day.title.trim() : tr('{0}종목', [count])),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              color: selected ? AppColors.onNeon : AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
    ];
    // PC 화면: 줄바꿈해서 모든 요일이 보이게 / 휴대폰: 옆으로 넘기기
    if (wrap) return Wrap(spacing: 6, runSpacing: 6, children: cards);
    return SizedBox(
      height: 58,
      child: ListView(scrollDirection: Axis.horizontal, children: cards),
    );
  }

  Widget _dayEditor(Program p, {bool table = false}) {
    final day = _currentDay;
    final list = day.exercises;
    final labels = exerciseLabels(list);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DarkCard(
          child: TextFormField(
            key: ValueKey('daytitle-$_week-$_day-$_formKey'),
            initialValue: day.title,
            enabled: _canEdit,
            decoration: InputDecoration(
              labelText: tr('W{0} {1}요일 이름 (선택)', [_week, weekdayName(_day)]),
              hintText: tr('예) 하체 A / 상체 / 전신'),
              border: InputBorder.none,
              filled: false,
            ),
            onChanged: (v) => _touch(() => day.title = v),
          ),
        ),
        if (table && list.isNotEmpty) ...[
          const SizedBox(height: 10),
          const _TableHeader(),
        ],
        if (list.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text(tr('종목이 없어요. 아래 버튼으로 추가해 주세요.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted)),
          ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: list.length,
          onReorder: _canEdit ? _reorder : (_, __) {},
          proxyDecorator: (child, _, __) => Material(
            color: Colors.transparent,
            elevation: 8,
            shadowColor: AppColors.neon.withValues(alpha: 0.4),
            child: child,
          ),
          itemBuilder: (context, i) {
            final e = list[i];
            final linkedNext = i + 1 < list.length && list[i + 1].superset;
            // PC 표 화면: 한 줄로 (세트마다 다르게 쓴 종목·펼친 종목은 카드로)
            if (table && !e.perSet && !e.hasCustomMetrics && !_expanded.contains(e)) {
              return _ExerciseRow(
                key: ObjectKey(e),
                index: i,
                label: labels[i],
                exercise: e,
                locked: _isRecorded(e),
                readOnly: !_canEdit,
                grouped: e.superset || linkedNext,
                oneRmOf: _oneRmRecord,
                lastWeek: _lastWeekText(e),
                onChanged: () => _touch(() {}),
                onExpand: () => setState(() => _expanded.add(e)),
                onDelete: () => _removeExercise(e),
                onDuplicate: () => _duplicate(e),
                onToggleSuperset: () => _toggleSuperset(e),
              );
            }
            if (table) {
              return Column(
                key: ObjectKey(e),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ExerciseCard(
                    key: ValueKey('card-${identityHashCode(e)}'),
                    index: i,
                    label: labels[i],
                    exercise: e,
                    locked: _isRecorded(e),
                    readOnly: !_canEdit,
                    grouped: e.superset || linkedNext,
                    linkedNext: linkedNext,
                    nameOptions: _nameOptions,
                    oneRmOf: _oneRmRecord,
                    lastWeek: _lastWeekText(e),
                    onChanged: () => _touch(() {}),
                    onDelete: () => _removeExercise(e),
                    onDuplicate: () => _duplicate(e),
                    onToggleSuperset: () => _toggleSuperset(e),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: e.perSet
                        ? Padding(
                            padding: const EdgeInsets.only(right: 8, bottom: 6),
                            child: Text(tr('세트마다 다르게 쓴 종목은 카드로 보여요'),
                                style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                          )
                        : TextButton.icon(
                            onPressed: () => setState(() => _expanded.remove(e)),
                            icon: const Icon(Icons.close_fullscreen_rounded, size: 16),
                            label: Text(tr('한 줄로 접기')),
                          ),
                  ),
                ],
              );
            }
            return _ExerciseCard(
              key: ObjectKey(e),
              index: i,
              label: labels[i],
              exercise: e,
              locked: _isRecorded(e),
              readOnly: !_canEdit,
              grouped: e.superset || linkedNext,
              linkedNext: linkedNext,
              nameOptions: _nameOptions,
              oneRmOf: _oneRmRecord,
              lastWeek: _lastWeekText(e),
              onChanged: () => _touch(() {}),
              onDelete: () => _removeExercise(e),
              onDuplicate: () => _duplicate(e),
              onToggleSuperset: () => _toggleSuperset(e),
            );
          },
        ),
        if (_canEdit) ...[
          const SizedBox(height: 4),
          SizedBox(
            height: 48,
            child: OutlinedButton.icon(
              onPressed: _addExercise,
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppColors.neon.withValues(alpha: 0.6), style: BorderStyle.solid),
              ),
              icon: const Icon(Icons.add_rounded),
              label: Text(tr('종목 추가')),
            ),
          ),
        ],
      ],
    );
  }
}

// ═════════════════════════════════════════════
// 작은 위젯들
// ═════════════════════════════════════════════

class _Cell extends StatelessWidget {
  const _Cell(this.text, {this.bold = false, this.color});
  final String text;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Text(text,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 12,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w400,
                color: color ?? AppColors.white)),
      );
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.text, {this.danger = false});
  final IconData icon;
  final String text;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = danger ? AppColors.danger : AppColors.white;
    return Row(
      children: [
        Icon(icon, size: 20, color: danger ? AppColors.danger : AppColors.neon),
        const SizedBox(width: 12),
        Text(text, style: TextStyle(color: c)),
      ],
    );
  }
}

/// 운동 요일 버튼 (월~일 한 줄)
class _DayToggle extends StatelessWidget {
  const _DayToggle({required this.label, required this.on, this.onTap});
  final String label;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? AppColors.neon : AppColors.bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: on ? AppColors.neon : AppColors.textMuted.withValues(alpha: 0.4)),
        ),
        child: Text(label,
            style: TextStyle(
                color: on ? AppColors.onNeon : AppColors.white,
                fontWeight: on ? FontWeight.w800 : FontWeight.w500)),
      ),
    );
  }
}

// ───────── 주차 복사 + 증량 ─────────

class _CopyOptions {
  _CopyOptions(this.count, this.weightInc, this.pctInc, this.rpeInc, this.recalc);
  final int count;
  final double weightInc;
  final double pctInc;
  final double rpeInc;
  final bool recalc;
}

class _CopyWeekDialog extends StatefulWidget {
  const _CopyWeekDialog({required this.fromWeek, required this.hasOneRm});
  final int fromWeek;
  final bool hasOneRm;

  @override
  State<_CopyWeekDialog> createState() => _CopyWeekDialogState();
}

class _CopyWeekDialogState extends State<_CopyWeekDialog> {
  int _count = 1;
  int _mode = 1; // 0: 그대로, 1: 무게 +kg, 2: %1RM +%
  final _w = TextEditingController(text: '2.5');
  final _p = TextEditingController(text: '2.5');
  final _r = TextEditingController();
  late bool _recalc = widget.hasOneRm;

  @override
  void dispose() {
    _w.dispose();
    _p.dispose();
    _r.dispose();
    super.dispose();
  }

  double _num(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0;

  Widget _modeChip(int v, String label) => ChoiceChip(
        label: Text(label),
        selected: _mode == v,
        showCheckmark: false,
        onSelected: (_) => setState(() => _mode = v),
      );

  @override
  Widget build(BuildContext context) {
    final to = tr('다음 {0}주', [_count]);
    return AlertDialog(
      title: Text(tr('W{0} 복사해서 새 주차 만들기', [widget.fromWeek])),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('몇 주를 만들까요?'), style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Row(
                children: [
                  IconButton.outlined(
                    onPressed: _count > 1 ? () => setState(() => _count--) : null,
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  Expanded(
                    child: Text(tr('{0}주', [_count]),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.neon)),
                  ),
                  IconButton.outlined(
                    onPressed: _count < 12 ? () => setState(() => _count++) : null,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(tr('주마다 증량'), style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                _modeChip(0, tr('그대로')),
                _modeChip(1, tr('무게 +{0}', [Units.w])),
                _modeChip(2, '%1RM +%'),
              ]),
              const SizedBox(height: 10),
              if (_mode == 1)
                TextField(
                  controller: _w,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: InputDecoration(labelText: tr('주마다 더할 무게'), suffixText: Units.w, helperText: tr('무게가 적힌 종목만 바뀌어요. 줄이려면 -2.5')),
                ),
              if (_mode == 2) ...[
                TextField(
                  controller: _p,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: InputDecoration(labelText: tr('주마다 더할 %1RM'), suffixText: '%', helperText: tr('%1RM이 적힌 종목만 바뀌어요')),
                ),
                FadeIn(child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _recalc,
                  onChanged: widget.hasOneRm ? (v) => setState(() => _recalc = v ?? false) : null,
                  title: Text(tr('바뀐 %로 무게도 다시 계산')),
                  subtitle: Text(widget.hasOneRm ? tr('애슬릿 1RM 기준 · {0} 단위', [Units.plateStep]) : tr('애슬릿 1RM 기록이 없어요'),
                      style: const TextStyle(fontSize: 12)),
                )),
              ],
              const SizedBox(height: 6),
              TextField(
                controller: _r,
                  onChanged: (_) => setState(() {}),
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(labelText: tr('RPE 변화 (선택)'), hintText: tr('예) 0.5'), helperText: tr('RPE가 적힌 종목만 · 1~10 사이로 맞춰요')),
              ),
              if (_mode != 2 && _num(_r) != 0)
                FadeIn(child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _recalc,
                  onChanged: widget.hasOneRm ? (v) => setState(() => _recalc = v ?? false) : null,
                  title: Text(tr('바뀐 RPE로 무게도 다시 계산')),
                  subtitle: Text(widget.hasOneRm ? tr('%1RM이 없는 종목은 횟수 + RPE 차트로 계산') : tr('애슬릿 1RM 기록이 없어요'),
                      style: const TextStyle(fontSize: 12)),
                )),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(10)),
                child: Text(
                  tr('{0} 동안 {1}{2} 바뀌어요.', [to, _mode == 1 ? tr('무게 {0}{1}씩', [_w.text, Units.w]) : _mode == 2 ? tr('%1RM {0}%씩', [_p.text]) : tr('같은 내용으로'), _r.text.trim().isEmpty ? '' : tr(', RPE {0}씩', [_r.text])]),
                  style: TextStyle(color: AppColors.neonSoft, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('취소'))),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _CopyOptions(
              _count,
              _mode == 1 ? _num(_w) : 0,
              _mode == 2 ? _num(_p) : 0,
              _num(_r),
              (_mode == 2 || _num(_r) != 0) && _recalc,
            ),
          ),
          child: Text(tr('{0}주 만들기', [_count])),
        ),
      ],
    );
  }
}

// ───────── 템플릿 고르기 ─────────

class _TemplatePicker extends StatefulWidget {
  const _TemplatePicker();

  @override
  State<_TemplatePicker> createState() => _TemplatePickerState();
}

class _TemplatePickerState extends State<_TemplatePicker> {
  late Future<List<ProgramTemplate>> _future = TemplateService.mine();

  Future<void> _delete(ProgramTemplate t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('템플릿 삭제')),
        content: Text(tr('"{0}" 템플릿을 삭제할까요?\n이미 만든 프로그램에는 영향이 없어요.', [t.title])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('삭제'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await TemplateService.delete(t.id);
      if (mounted) setState(() => _future = TemplateService.mine());
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(tr('템플릿 불러오기'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(tr('프로그램 편집 화면 ⋮ → "템플릿으로 저장"으로 만들 수 있어요.'),
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
            ),
            Flexible(
              child: FutureBuilder<List<ProgramTemplate>>(
                future: _future,
                builder: (context, snap) {
                  if (!snap.hasData && !snap.hasError) {
                    return const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: InfinityLoader()),
                    );
                  }
                  if (snap.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(friendlyError(snap.error!), style: TextStyle(color: AppColors.danger)),
                    );
                  }
                  final list = snap.data!;
                  if (list.isEmpty) {
                    return Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(tr('아직 저장한 템플릿이 없어요.'),
                          textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
                    );
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final t = list[i];
                      return FadeIn(child: ListTile(
                        leading: Icon(Icons.description_rounded, color: AppColors.neon),
                        title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                            tr('{0}주 · 주 {1}일 · 종목 {2}개 · {3}', [t.weekCount, t.trainingDays.length, t.exerciseCount, fmtMonthDay(t.updatedAt)]),
                            style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                        trailing: IconButton(
                          tooltip: tr('템플릿 삭제'),
                          icon: Icon(Icons.delete_outline_rounded, color: AppColors.textMuted),
                          onPressed: () => _delete(t),
                        ),
                        onTap: () => Navigator.pop(context, t),
                      ));
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────── 종목 카드 ─────────

/// 숫자 칸 하나 (작고 가운데 정렬)
class _NumBox extends StatelessWidget {
  const _NumBox({
    required this.controller,
    required this.label,
    required this.onChanged,
    this.hint,
    this.enabled = true,
    this.highlight = false,
    this.text = false,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final ValueChanged<String> onChanged;
  final bool enabled;
  final bool highlight; // 자동 계산된 값
  final bool text; // 글자 입력 허용 (횟수: 8-10, 최대)

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      textAlign: TextAlign.center,
      keyboardType: text ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true),
      style: TextStyle(
          fontWeight: FontWeight.w700,
          color: highlight ? AppColors.neon : AppColors.white),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        filled: true,
        fillColor: AppColors.bg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        floatingLabelAlignment: FloatingLabelAlignment.center,
      ),
      onChanged: onChanged,
    );
  }
}

/// 세트별 처방 한 줄의 입력칸들
class _SetCtrls {
  _SetCtrls(SetPlan s)
      : reps = TextEditingController(text: s.reps),
        weight = TextEditingController(text: wText(s.weightKg)),
        pct = TextEditingController(text: fmtNum(s.percent1rm)),
        rpe = TextEditingController(text: fmtNum(s.rpe)),
        rir = TextEditingController(text: fmtNum(s.rir));
  final TextEditingController reps, weight, pct, rpe, rir;
  bool auto = false; // 무게가 %로 자동 계산된 상태

  void dispose() {
    reps.dispose();
    weight.dispose();
    pct.dispose();
    rpe.dispose();
    rir.dispose();
  }
}

// ═════════════════════════════════════════════
// PC 화면: 종목 한 줄 (표 형식)
// ═════════════════════════════════════════════

/// 표 머리글 (PC 화면)
class _TableHeader extends StatelessWidget {
  const _TableHeader();

  @override
  Widget build(BuildContext context) {
    Widget h(String t, {int flex = 1, TextAlign align = TextAlign.center}) => Expanded(
          flex: flex,
          child: Text(t,
              textAlign: align,
              style: TextStyle(color: AppColors.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      child: Row(
        children: [
          const SizedBox(width: 62),
          h(tr('종목'), flex: 5, align: TextAlign.start),
          h(tr('세트')),
          h(tr('횟수')),
          h(tr('무게({0})', [Units.w]), flex: 2),
          h('%1RM'),
          h('RPE'),
          h(tr('휴식(초)')),
          h(tr('지난주 실제'), flex: 4, align: TextAlign.start),
          const SizedBox(width: 72),
        ],
      ),
    );
  }
}

class _ExerciseRow extends StatefulWidget {
  const _ExerciseRow({
    super.key,
    required this.index,
    required this.label,
    required this.exercise,
    required this.locked,
    required this.readOnly,
    required this.grouped,
    required this.oneRmOf,
    required this.lastWeek,
    required this.onChanged,
    required this.onExpand,
    required this.onDelete,
    required this.onDuplicate,
    required this.onToggleSuperset,
  });

  final int index;
  final String label;
  final ProgramExercise exercise;
  final bool locked;
  final bool readOnly;
  final bool grouped;
  final PerfRecord? Function(String name) oneRmOf;
  final String? lastWeek;
  final VoidCallback onChanged;
  final VoidCallback onExpand;
  final VoidCallback onDelete;
  final VoidCallback onDuplicate;
  final VoidCallback onToggleSuperset;

  @override
  State<_ExerciseRow> createState() => _ExerciseRowState();
}

class _ExerciseRowState extends State<_ExerciseRow> {
  ProgramExercise get e => widget.exercise;

  late final _name = TextEditingController(text: e.name);
  late final _sets = TextEditingController(text: e.sets?.toString() ?? '');
  late final _reps = TextEditingController(text: e.reps);
  late final _weight = TextEditingController(text: wText(e.weightKg));
  late final _pct = TextEditingController(text: fmtNum(e.percent1rm));
  late final _rpe = TextEditingController(text: fmtNum(e.rpe));
  late final _rest = TextEditingController(text: e.restSec?.toString() ?? '');

  /// 무게가 %·RPE로 자동 계산된 상태
  late bool _auto = e.weightKg != null && e.weightKg == _target();

  @override
  void dispose() {
    for (final c in [_name, _sets, _reps, _weight, _pct, _rpe, _rest]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _ExerciseRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 바깥에서 바뀐 값(1RM 다시 계산·템플릿 등)을 칸에 맞춤
    void sync(TextEditingController c, String text, bool same) {
      if (!same) c.text = text;
    }

    final curW = Units.toKg(_parse(_weight.text));
    sync(_weight, wText(e.weightKg),
        (curW == null && e.weightKg == null) || (curW != null && e.weightKg != null && (curW - e.weightKg!).abs() < 0.01));
    sync(_pct, fmtNum(e.percent1rm), _parse(_pct.text) == e.percent1rm);
    sync(_rpe, fmtNum(e.rpe), _parse(_rpe.text) == e.rpe);
    sync(_sets, e.sets?.toString() ?? '', int.tryParse(_sets.text.trim()) == e.sets);
    sync(_reps, e.reps, _reps.text == e.reps);
    sync(_name, e.name, _name.text == e.name);
  }

  double? _target() {
    final r = widget.oneRmOf(e.name);
    final pct = effectivePercent(e.percent1rm, e.reps, effectiveRpe(e.rpe, e.rir));
    if (r == null || pct == null) return null;
    return Units.plate(r.valueKg * pct / 100);
  }

  /// %·횟수·RPE가 바뀌면 무게 자동 채우기
  void _autoWeight() {
    final w = _target();
    if (w != null && (_auto || e.weightKg == null)) {
      e.weightKg = w;
      _weight.text = wText(w);
      _auto = true;
    }
  }

  void _changed() {
    setState(() {});
    widget.onChanged();
  }

  Widget _cell(TextEditingController c, ValueChanged<String> onChanged,
      {int flex = 1, bool number = true, bool highlight = false, String hint = ''}) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TextField(
          controller: c,
          enabled: !widget.readOnly,
          textAlign: TextAlign.center,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: highlight ? AppColors.neon : AppColors.white),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w400),
            filled: true,
            fillColor: AppColors.bg,
            contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.neon, width: 1.4),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.line),
            ),
          ),
          onChanged: onChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ro = widget.readOnly;
    final isLetter = int.tryParse(widget.label) == null;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: widget.grouped ? AppColors.neonSoft.withValues(alpha: 0.5) : Colors.transparent),
      ),
      child: Row(
        children: [
          // 끌어서 순서 바꾸기
          ReorderableDragStartListener(
            index: widget.index,
            enabled: !ro,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 2),
              child: Icon(Icons.drag_indicator_rounded, color: AppColors.textMuted, size: 20),
            ),
          ),
          Container(
            width: 34,
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: isLetter ? AppColors.neonSoft : AppColors.neon),
            ),
            child: Text(widget.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: isLetter ? AppColors.neonSoft : AppColors.neon)),
          ),
          _cell(_name, (v) {
            e.name = v;
            _autoWeight();
            _changed();
          }, flex: 5, number: false, hint: tr('종목 이름')),
          _cell(_sets, (v) {
            e.sets = int.tryParse(v.trim());
            _changed();
          }),
          _cell(_reps, (v) {
            e.reps = v.trim();
            _autoWeight();
            _changed();
          }, number: false),
          _cell(_weight, (v) {
            e.weightKg = Units.toKg(_parse(v));
            _auto = false;
            _changed();
          }, flex: 2, highlight: _auto),
          _cell(_pct, (v) {
            e.percent1rm = _parse(v);
            _autoWeight();
            _changed();
          }, hint: '%'),
          _cell(_rpe, (v) {
            e.rpe = _parse(v);
            _autoWeight();
            _changed();
          }, hint: 'RPE'),
          _cell(_rest, (v) {
            e.restSec = int.tryParse(v.trim());
            _changed();
          }),
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(widget.lastWeek ?? '-',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
            ),
          ),
          IconButton(
            tooltip: tr('자세히 (세트별·메모)'),
            visualDensity: VisualDensity.compact,
            onPressed: widget.onExpand,
            icon: Icon(e.memo.trim().isNotEmpty ? Icons.sticky_note_2_rounded : Icons.open_in_full_rounded,
                size: 18, color: AppColors.textMuted),
          ),
          PopupMenuButton<String>(
            tooltip: tr('종목 메뉴'),
            enabled: !ro,
            icon: Icon(Icons.more_vert_rounded, size: 20, color: AppColors.textMuted),
            onSelected: (v) {
              switch (v) {
                case 'dup':
                  widget.onDuplicate();
                case 'ss':
                  widget.onToggleSuperset();
                case 'del':
                  widget.onDelete();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'dup', child: _MenuRow(Icons.copy_rounded, tr('복제'))),
              if (widget.index > 0)
                PopupMenuItem(
                    value: 'ss',
                    child: _MenuRow(Icons.link_rounded,
                        e.superset ? tr('슈퍼세트 풀기') : tr('위 종목과 슈퍼세트로 묶기'))),
              PopupMenuItem(
                  value: 'del',
                  enabled: !widget.locked,
                  child: _MenuRow(Icons.delete_outline_rounded,
                      widget.locked ? tr('삭제 (기록 있음)') : tr('삭제'), danger: true)),
            ],
          ),
        ],
      ),
    );
  }
}

double? _parse(String v) => double.tryParse(v.trim().replaceAll(',', '.'));

class _ExerciseCard extends StatefulWidget {
  const _ExerciseCard({
    super.key,
    required this.index,
    required this.label,
    required this.exercise,
    required this.locked,
    required this.readOnly,
    required this.grouped,
    required this.linkedNext,
    required this.nameOptions,
    required this.oneRmOf,
    required this.lastWeek,
    required this.onChanged,
    required this.onDelete,
    required this.onDuplicate,
    required this.onToggleSuperset,
  });

  final int index;
  final String label;
  final ProgramExercise exercise;
  final bool locked; // 애슬릿 기록 있음 → 삭제 불가
  final bool readOnly;
  final bool grouped; // 슈퍼세트 묶음에 속함
  final bool linkedNext; // 다음 종목과 묶여 있음
  final List<String> nameOptions;
  final PerfRecord? Function(String name) oneRmOf;
  final String? lastWeek;
  final VoidCallback onChanged;
  final VoidCallback onDelete;
  final VoidCallback onDuplicate;
  final VoidCallback onToggleSuperset;

  @override
  State<_ExerciseCard> createState() => _ExerciseCardState();
}

class _ExerciseCardState extends State<_ExerciseCard> {
  ProgramExercise get e => widget.exercise;

  late final _name = TextEditingController(text: e.name);
  late final _nameFocus = FocusNode();
  late final _sets = TextEditingController(text: e.sets?.toString() ?? '');
  late final _reps = TextEditingController(text: e.reps);
  late final _weight = TextEditingController(text: wText(e.weightKg));
  late final _pct = TextEditingController(text: fmtNum(e.percent1rm));
  late final _rpe = TextEditingController(text: fmtNum(e.rpe));
  late final _rest = TextEditingController(text: e.restSec?.toString() ?? '');
  late final _memo = TextEditingController(text: e.memo);
  late List<_SetCtrls> _setRows = e.setPlan.map(_SetCtrls.new).toList();
  bool _auto = false;
  late bool _showMemo = e.memo.isNotEmpty;

  @override
  void initState() {
    super.initState();
    // 이미 저장된 무게가 %로 계산한 값과 같으면 계속 자동으로 따라가게
    final calc = _target(e.percent1rm, e.reps, effectiveRpe(e.rpe, e.rir));
    _auto = calc != null && calc == e.weightKg;
    for (var i = 0; i < _setRows.length; i++) {
      final sp = e.setPlan[i];
      final c = _target(sp.percent1rm, sp.reps, effectiveRpe(sp.rpe, sp.rir));
      _setRows[i].auto = c != null && c == sp.weightKg;
    }
  }

  @override
  void didUpdateWidget(covariant _ExerciseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 바깥에서 값이 바뀐 경우(1RM으로 다시 계산 등) 입력칸도 맞춤
    void sync(TextEditingController c, double? v) {
      if (_parse(c.text) != v) c.text = fmtNum(v);
    }

    // 무게 칸: kg로 비교 (lb 입력 중 글자가 바뀌지 않게)
    void syncW(TextEditingController c, double? kg) {
      final cur = Units.toKg(_parse(c.text));
      if (cur == null && kg == null) return;
      if (cur == null || kg == null || (cur - kg).abs() > 0.01) c.text = wText(kg);
    }

    if (!e.perSet) {
      syncW(_weight, e.weightKg);
      sync(_pct, e.percent1rm);
      sync(_rpe, e.rpe);
    } else if (_setRows.length == e.setPlan.length) {
      for (var i = 0; i < _setRows.length; i++) {
        syncW(_setRows[i].weight, e.setPlan[i].weightKg);
        sync(_setRows[i].pct, e.setPlan[i].percent1rm);
        sync(_setRows[i].rpe, e.setPlan[i].rpe);
      }
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _sets, _reps, _weight, _pct, _rpe, _rest, _memo, ..._mCtrls.values]) {
      c.dispose();
    }
    _nameFocus.dispose();
    for (final r in _setRows) {
      r.dispose();
    }
    super.dispose();
  }

  PerfRecord? get _oneRm => widget.oneRmOf(e.name);

  double? _calc(double? pct) {
    final r = _oneRm;
    if (r == null || pct == null) return null;
    return Units.plate(r.valueKg * pct / 100);
  }

  void _changed() => widget.onChanged();

  /// 처방 → 무게 (%1RM 우선, 없으면 횟수 + RPE 차트)
  double? _target(double? pct, String reps, double? rpe) =>
      _calc(effectivePercent(pct, reps, rpe));

  /// 무게가 비었거나 자동 상태면 처방에 맞춰 무게 다시 채우기
  void _autoSimple() {
    final w = _target(e.percent1rm, e.reps, effectiveRpe(e.rpe, e.rir));
    if (w != null && (_auto || e.weightKg == null)) {
      e.weightKg = w;
      _weight.text = wText(w);
      _auto = true;
    }
  }

  void _autoRow(int i) {
    final sp = e.setPlan[i];
    final w = _target(sp.percent1rm, sp.reps, effectiveRpe(sp.rpe, sp.rir));
    if (w != null && (_setRows[i].auto || sp.weightKg == null)) {
      sp.weightKg = w;
      _setRows[i].weight.text = wText(w);
      _setRows[i].auto = true;
    }
  }

  // %·횟수·RPE가 바뀌면 무게 자동 계산
  void _onPct(String v) {
    e.percent1rm = _parse(v);
    _autoSimple();
    setState(() {});
    _changed();
  }

  void _onWeight(String v) {
    e.weightKg = Units.toKg(_parse(v));
    _auto = false;
    setState(() {});
    _changed();
  }

  void _onName(String v) {
    e.name = v.trim();
    // 이름이 바뀌면 1RM도 바뀔 수 있음 → 자동 무게 다시 계산
    if (!e.perSet) {
      _autoSimple();
    } else {
      for (var i = 0; i < e.setPlan.length; i++) {
        _autoRow(i);
      }
    }
    setState(() {});
    _changed();
  }

  /// 모든 세트 같게 ↔ 세트마다 다르게
  void _setPerSet(bool on) {
    if (on == e.perSet) return;
    setState(() {
      if (on) {
        final n = (e.sets ?? 3).clamp(1, 30);
        e.setPlan = [
          for (var i = 0; i < n; i++)
            SetPlan(reps: e.reps, weightKg: e.weightKg, percent1rm: e.percent1rm, rpe: e.rpe, rir: e.rir)
        ];
        e.sets = n;
      } else {
        // 첫 세트 값을 대표값으로
        final f = e.setPlan.isEmpty ? null : e.setPlan.first;
        e.sets = e.setPlan.length;
        if (f != null) {
          e.reps = f.reps;
          e.weightKg = f.weightKg;
          e.percent1rm = f.percent1rm;
          e.rpe = f.rpe;
          if (e.isOn('rir')) e.setMetric('rir', f.rir);
        }
        e.setPlan = [];
        _sets.text = e.sets?.toString() ?? '';
        _reps.text = e.reps;
        _weight.text = wText(e.weightKg);
        _pct.text = fmtNum(e.percent1rm);
        _rpe.text = fmtNum(e.rpe);
      }
      for (final r in _setRows) {
        r.dispose();
      }
      _setRows = e.setPlan.map(_SetCtrls.new).toList();
    });
    _changed();
  }

  void _addSetRow() {
    final last = e.setPlan.isEmpty ? SetPlan() : e.setPlan.last.copy();
    setState(() {
      e.setPlan.add(last);
      e.sets = e.setPlan.length;
      _setRows.add(_SetCtrls(last));
    });
    _changed();
  }

  void _removeSetRow(int i) {
    if (e.setPlan.length <= 1) {
      _setPerSet(false);
      return;
    }
    setState(() {
      e.setPlan.removeAt(i);
      e.sets = e.setPlan.length;
      _setRows.removeAt(i).dispose();
    });
    _changed();
  }

  Widget _nameField() {
    return RawAutocomplete<String>(
      textEditingController: _name,
      focusNode: _nameFocus,
      optionsBuilder: (v) {
        final q = _norm(v.text);
        if (q.isEmpty) return const Iterable<String>.empty();
        return widget.nameOptions
            .where((o) => _norm(o).contains(q) && _norm(o) != q)
            .take(8);
      },
      onSelected: _onName,
      fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
        controller: controller,
        focusNode: focus,
        enabled: !widget.readOnly,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        decoration: InputDecoration(
          hintText: tr('종목 이름 (예: 백 스쿼트)'),
          isDense: true,
          border: InputBorder.none,
          filled: false,
        ),
        onChanged: _onName,
        onSubmitted: (_) => onSubmit(),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          color: AppColors.surface,
          elevation: 8,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260, maxWidth: 320),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              children: [
                for (final o in options)
                  InkWell(
                    onTap: () => onSelected(o),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          Expanded(child: Text(o)),
                          if (widget.oneRmOf(o) != null)
                            Text('1RM ${widget.oneRmOf(o)!.valueLabel}',
                                style: TextStyle(color: AppColors.neon, fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 1RM · 무게 계산 안내 한 줄
  Widget? _oneRmLine() {
    final r = _oneRm;
    if (e.name.trim().isEmpty) return null;
    if (r == null) {
      final uses = effectivePercent(e.percent1rm, e.reps, effectiveRpe(e.rpe, e.rir)) != null ||
          e.setPlan.any((s) => effectivePercent(s.percent1rm, s.reps, effectiveRpe(s.rpe, s.rir)) != null);
      if (!uses) return null;
      return Text(tr('이 종목은 애슬릿 1RM 기록이 없어서 무게를 자동 계산할 수 없어요.'),
          style: TextStyle(color: AppColors.textMuted, fontSize: 12));
    }
    if (e.perSet) {
      return Text.rich(TextSpan(children: [
        TextSpan(text: '${r.oneRmLabel} ${r.valueLabel}', style: TextStyle(color: AppColors.neon, fontWeight: FontWeight.w800)),
        TextSpan(text: tr('  · 세트마다 % 또는 횟수+RPE를 적으면 무게가 채워져요'), style: TextStyle(color: AppColors.textMuted)),
      ]), style: const TextStyle(fontSize: 12));
    }
    final pct = e.percent1rm;
    final reps = int.tryParse(e.reps.trim());
    final er = effectiveRpe(e.rpe, e.rir); // RPE 없으면 RIR 로 (RIR 2 = RPE 8)
    final rpePct = (pct == null && reps != null && er != null) ? rpePercent(reps, er) : null;
    final w = _calc(pct ?? rpePct);
    return Text.rich(TextSpan(children: [
      TextSpan(text: '${r.oneRmLabel} ${r.valueLabel}', style: TextStyle(color: AppColors.neon, fontWeight: FontWeight.w800)),
      if (pct != null && w != null)
        TextSpan(text: tr('  ×  {0}%  =  {1}{2}', [fmtNum(pct), fmtW(w), _auto ? tr(' (자동 입력)') : '']),
            style: TextStyle(color: AppColors.neonSoft)),
      if (pct == null && rpePct != null && w != null)
        TextSpan(text: tr('  ·  {0}회 @RPE {1} ≈ {2}%  =  {3}{4}', [reps, fmtNum(er), fmtNum(rpePct), fmtW(w), _auto ? tr(' (자동 입력)') : '']),
            style: TextStyle(color: AppColors.neonSoft)),
      if (pct == null && rpePct == null)
        TextSpan(text: tr('  · %1RM 또는 횟수+RPE를 적으면 무게가 자동으로 채워져요'), style: TextStyle(color: AppColors.textMuted)),
    ]), style: const TextStyle(fontSize: 12));
  }

  Widget _simpleGrid() {
    final ro = widget.readOnly;
    Widget cell(Widget w) => Expanded(child: w);
    return Column(
      children: [
        Row(children: [
          cell(_NumBox(controller: _sets, label: tr('세트'), enabled: !ro, onChanged: (v) {
            e.sets = int.tryParse(v.trim());
            _changed();
          })),
          const SizedBox(width: 6),
          cell(_NumBox(controller: _reps, label: tr('횟수'), hint: '5 / 8-10', text: true, enabled: !ro, onChanged: (v) {
            e.reps = v.trim();
            _autoSimple();
            setState(() {});
            _changed();
          })),
          const SizedBox(width: 6),
          if (!e.isOff('rest')) ...[
            const SizedBox(width: 6),
            cell(_NumBox(controller: _rest, label: tr('휴식(초)'), enabled: !ro, onChanged: (v) {
              e.restSec = int.tryParse(v.trim());
              _changed();
            })),
          ],
        ]),
        if (!(e.isOff('pct') && e.isOff('weight') && e.isOff('rpe'))) ...[
          const SizedBox(height: 8),
          Row(children: [
            if (!e.isOff('pct')) cell(_NumBox(controller: _pct, label: '%1RM', enabled: !ro, onChanged: _onPct)),
            if (!e.isOff('weight')) ...[
              if (!e.isOff('pct')) const SizedBox(width: 6),
              cell(_NumBox(controller: _weight, label: tr('무게({0})', [Units.w]), enabled: !ro, highlight: _auto, onChanged: _onWeight)),
            ],
            if (!e.isOff('rpe')) ...[
              if (!e.isOff('pct') || !e.isOff('weight')) const SizedBox(width: 6),
              cell(_NumBox(controller: _rpe, label: 'RPE', enabled: !ro, onChanged: (v) {
                e.rpe = _parse(v);
                _autoSimple();
                setState(() {});
                _changed();
              })),
            ],
          ]),
        ],
      ],
    );
  }

  // ───────── 추가 지표 (+/−) ─────────
  final Map<String, TextEditingController> _mCtrls = {};

  TextEditingController _mc(String k) =>
      _mCtrls.putIfAbsent(k, () => TextEditingController(text: metricInputText(k, e.metric(k))));

  /// 켠 추가 지표 입력칸들 (각각 − 로 빼기)
  Widget _metricsSection() {
    final ro = widget.readOnly;
    final keys = [
      for (final k in e.metricsOn)
        if (!(k == 'rir' && e.perSet)) k, // 세트마다 다르게면 RIR 은 세트 줄에
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (keys.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 8,
            children: [
              for (final k in keys)
                SizedBox(
                  width: k == 'format' ? 168 : 128,
                  child: Row(
                    children: [
                      Expanded(
                        child: k == 'format'
                            ? DropdownButtonFormField<String>(
                                initialValue: e.metric('format') as String?,
                                isDense: true,
                                decoration: InputDecoration(labelText: metricName(k), isDense: true),
                                items: [
                                  for (final f in metricFormats)
                                    DropdownMenuItem(value: f, child: Text(formatName(f))),
                                ],
                                onChanged: ro
                                    ? null
                                    : (v) {
                                        e.setMetric('format', v);
                                        _changed();
                                      },
                              )
                            : _NumBox(
                                controller: _mc(k),
                                label: metricUnit(k).isEmpty ? metricName(k) : '${metricName(k)}(${metricUnit(k)})',
                                hint: k == 'tempo' ? '3-1-1-0' : k == 'time_sec' ? '10:00' : null,
                                text: k == 'tempo' || k == 'time_sec',
                                enabled: !ro,
                                onChanged: (v) {
                                  e.setMetric(k, parseMetric(k, v));
                                  if (k == 'rir') _autoSimple(); // RIR → 무게 추천
                                  setState(() {});
                                  _changed();
                                },
                              ),
                      ),
                      if (!ro)
                        IconButton(
                          tooltip: tr('{0} 빼기', [metricName(k)]),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                          onPressed: () => _toggleMetric(k, false),
                          icon: Icon(Icons.remove_circle_outline_rounded, size: 18, color: AppColors.textMuted),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ],
        if (!ro)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _openMetricSheet,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(tr('지표 추가 · 빼기')),
            ),
          ),
      ],
    );
  }

  void _toggleMetric(String k, bool on) {
    setState(() {
      e.setMetricOn(k, on);
      if (!on) _mCtrls.remove(k)?.dispose();
      if (k == 'rir') {
        for (final r in _setRows) {
          r.rir.text = '';
        }
        _autoSimple();
      }
    });
    _changed();
  }

  void _toggleBase(String k, bool hidden) {
    setState(() {
      e.setBaseHidden(k, hidden);
      if (hidden) {
        switch (k) {
          case 'weight':
            _weight.clear();
            _auto = false;
          case 'pct':
            _pct.clear();
          case 'rpe':
            _rpe.clear();
          case 'rest':
            _rest.clear();
        }
        for (final r in _setRows) {
          if (k == 'weight') r.weight.clear();
          if (k == 'pct') r.pct.clear();
          if (k == 'rpe') r.rpe.clear();
        }
      }
    });
    _changed();
  }

  /// + 지표: 추가 지표 켜기/끄기, 기본 칸 숨기기/보이기
  Future<void> _openMetricSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Text(tr('{0} · 운동 지표', [e.name.isEmpty ? tr('종목') : e.name]),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(tr('켠 지표는 애슬릿 화면의 계획에 같이 보여요. 시간·라운드·거리·칼로리·높이는 애슬릿이 결과를 적을 수 있어요.'),
                      style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ),
                SectionTitle(tr('추가 지표')),
                for (final k in extraMetrics)
                  CheckboxListTile(
                    dense: true,
                    value: e.isOn(k),
                    title: Text(metricName(k), style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(metricHelp(k), style: const TextStyle(fontSize: 12)),
                    onChanged: (v) {
                      _toggleMetric(k, v == true);
                      setSheet(() {});
                    },
                  ),
                SectionTitle(tr('기본 칸 숨기기')),
                for (final k in hideableBase)
                  CheckboxListTile(
                    dense: true,
                    value: e.isOff(k),
                    title: Text(tr('{0} 숨기기', [metricName(k)]), style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(metricHelp(k), style: const TextStyle(fontSize: 12)),
                    onChanged: (v) {
                      _toggleBase(k, v == true);
                      setSheet(() {});
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _perSetTable() {
    final ro = widget.readOnly;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _setRows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  child: Text(tr('{0}세트', [i + 1]),
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted, fontWeight: FontWeight.w700)),
                ),
                Expanded(child: _NumBox(controller: _setRows[i].reps, label: tr('횟수'), text: true, enabled: !ro, onChanged: (v) {
                  e.setPlan[i].reps = v.trim();
                  _autoRow(i);
                  setState(() {});
                  _changed();
                })),
                if (!e.isOff('pct')) ...[
                const SizedBox(width: 4),
                Expanded(child: _NumBox(controller: _setRows[i].pct, label: '%', enabled: !ro, onChanged: (v) {
                  e.setPlan[i].percent1rm = _parse(v);
                  _autoRow(i);
                  setState(() {});
                  _changed();
                })),
                ],
                if (!e.isOff('weight')) ...[
                const SizedBox(width: 4),
                Expanded(
                  flex: 2,
                  child: _NumBox(
                    controller: _setRows[i].weight,
                    label: Units.w,
                    enabled: !ro,
                    highlight: _setRows[i].auto,
                    onChanged: (v) {
                      e.setPlan[i].weightKg = Units.toKg(_parse(v));
                      _setRows[i].auto = false;
                      setState(() {});
                      _changed();
                    },
                  ),
                ),
                ],
                if (!e.isOff('rpe')) ...[
                const SizedBox(width: 4),
                Expanded(child: _NumBox(controller: _setRows[i].rpe, label: 'RPE', enabled: !ro, onChanged: (v) {
                  e.setPlan[i].rpe = _parse(v);
                  _autoRow(i);
                  setState(() {});
                  _changed();
                })),
                ],
                if (e.isOn('rir')) ...[
                  const SizedBox(width: 4),
                  Expanded(child: _NumBox(controller: _setRows[i].rir, label: 'RIR', enabled: !ro, onChanged: (v) {
                    e.setPlan[i].rir = _parse(v);
                    _autoRow(i);
                    setState(() {});
                    _changed();
                  })),
                ],
                if (!ro)
                  IconButton(
                    tooltip: tr('세트 빼기'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _removeSetRow(i),
                    icon: Icon(Icons.remove_circle_outline_rounded, size: 20, color: AppColors.textMuted),
                  ),
              ],
            ),
          ),
        if (!ro)
          Row(
            children: [
              TextButton.icon(
                onPressed: _addSetRow,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(tr('세트 추가')),
              ),
              const Spacer(),
              SizedBox(
                width: 110,
                child: _NumBox(controller: _rest, label: tr('휴식(초)'), onChanged: (v) {
                  e.restSec = int.tryParse(v.trim());
                  _changed();
                }),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ro = widget.readOnly;
    final isLetter = int.tryParse(widget.label) == null;
    final oneRmLine = _oneRmLine();
    return Padding(
      // 슈퍼세트로 묶인 카드끼리는 붙여서 하나처럼 보이게
      padding: EdgeInsets.only(bottom: widget.linkedNext ? 2 : 10),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(e.superset ? 4 : 16),
            bottom: Radius.circular(widget.linkedNext ? 4 : 16),
          ),
          border: Border.all(color: AppColors.neonSoft.withValues(alpha: 0.25)),
        ),
        child: Stack(
          children: [
            // 슈퍼세트 묶음 표시: 왼쪽 하늘색 줄
            if (widget.grouped)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: Container(width: 4, color: AppColors.neon),
              ),
            Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 머리: 끌기 손잡이 · 번호 · 이름 · 메뉴
            Row(
              children: [
                if (!ro)
                  ReorderableDragStartListener(
                    index: widget.index,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                      child: Icon(Icons.drag_indicator_rounded, color: AppColors.textMuted),
                    ),
                  ),
                Container(
                  constraints: const BoxConstraints(minWidth: 30),
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.neon,
                    borderRadius: BorderRadius.circular(isLetter ? 8 : 15),
                  ),
                  child: Text(widget.label,
                      style: TextStyle(color: AppColors.onNeon, fontWeight: FontWeight.w900, fontSize: 13)),
                ),
                const SizedBox(width: 10),
                Expanded(child: _nameField()),
                if (widget.locked)
                  Tooltip(
                    message: tr('애슬릿 기록이 있어서 지울 수 없어요 (수정은 가능)'),
                    child: Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(Icons.lock_rounded, size: 18, color: AppColors.warn),
                    ),
                  ),
                if (!ro)
                  PopupMenuButton<String>(
                    tooltip: tr('종목 메뉴'),
                    icon: const Icon(Icons.more_vert_rounded),
                    onSelected: (v) {
                      switch (v) {
                        case 'perset':
                          _setPerSet(!e.perSet);
                        case 'superset':
                          widget.onToggleSuperset();
                        case 'memo':
                          setState(() => _showMemo = true);
                        case 'dup':
                          widget.onDuplicate();
                        case 'del':
                          widget.onDelete();
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'perset',
                        child: _MenuRow(Icons.view_list_rounded, e.perSet ? tr('모든 세트 같게') : tr('세트마다 다르게')),
                      ),
                      if (widget.index > 0)
                        PopupMenuItem(
                          value: 'superset',
                          child: _MenuRow(Icons.link_rounded, e.superset ? tr('슈퍼세트 풀기') : tr('위 종목과 슈퍼세트로 묶기')),
                        ),
                      if (!_showMemo)
                        PopupMenuItem(value: 'memo', child: _MenuRow(Icons.sticky_note_2_outlined, tr('메모 추가'))),
                      PopupMenuItem(value: 'dup', child: _MenuRow(Icons.copy_rounded, tr('복제'))),
                      PopupMenuItem(
                        value: 'del',
                        enabled: !widget.locked,
                        child: _MenuRow(Icons.delete_outline_rounded, widget.locked ? tr('삭제 (기록 있음)') : tr('삭제'), danger: true),
                      ),
                    ],
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.lastWeek != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.bg,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.history_rounded, size: 15, color: AppColors.textMuted),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(widget.lastWeek!,
                                style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          ),
                        ],
                      ),
                    ),
                  if (oneRmLine != null)
                    Padding(padding: const EdgeInsets.only(bottom: 8), child: oneRmLine),
                  // 모든 세트 같게 / 세트마다 다르게
                  if (!ro)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          selectedBackgroundColor: AppColors.neon,
                          selectedForegroundColor: AppColors.onNeon,
                          foregroundColor: AppColors.white,
                        ),
                        segments: [
                          ButtonSegment(value: false, label: Text(tr('모든 세트 같게'))),
                          ButtonSegment(value: true, label: Text(tr('세트마다 다르게'))),
                        ],
                        selected: {e.perSet},
                        onSelectionChanged: (s) => _setPerSet(s.first),
                      ),
                    ),
                  e.perSet ? _perSetTable() : _simpleGrid(),
                  _metricsSection(),
                  if (_showMemo || e.memo.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: TextField(
                        controller: _memo,
                        enabled: !ro,
                        minLines: 1,
                        maxLines: 3,
                        decoration: InputDecoration(
                          labelText: tr('코치 메모'),
                          hintText: tr('자세 포인트, 템포 등'),
                          isDense: true,
                        ),
                        onChanged: (v) {
                          e.memo = v;
                          _changed();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
            ),
          ],
        ),
      ),
    );
  }
}
