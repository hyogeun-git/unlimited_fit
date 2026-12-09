import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../models/metrics.dart';
import '../models/program.dart';
import '../i18n/i18n.dart';

/// 시트 불러오기 결과
class SheetImportResult {
  SheetImportResult({
    required this.days,
    required this.errors,
    this.headerRow,
  });

  final List<ProgramDay> days;
  final List<String> errors;
  final int? headerRow;

  int get exerciseCount =>
      days.fold<int>(0, (sum, d) => sum + d.exercises.length);

  int get weekCount =>
      days.isEmpty ? 0 : days.map((d) => d.week).reduce((a, b) => a > b ? a : b);

  /// 시트에 나온 요일들 (정렬)
  List<int> get trainingDays => (days.map((d) => d.day).toSet().toList()..sort());
}

/// 사용자에게 보여줄 불러오기 오류
class SheetException implements Exception {
  SheetException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 구글 시트 / 엑셀(xlsx) / CSV → 프로그램
/// (규칙은 tools/sheet_rules/ 의 파이썬 기준 구현·테스트와 같음)
class SheetImport {
  // ───────── 가져오기 ─────────

  /// 구글 시트 링크 → CSV 내려받기 ('링크가 있는 모든 사용자' 공유 필요)
  static Future<List<List<String>>> fetchGoogleSheet(String url) async {
    final idMatch =
        RegExp(r'/spreadsheets/d/([a-zA-Z0-9_-]+)').firstMatch(url.trim());
    if (idMatch == null) {
      throw SheetException(tr('구글 시트 주소가 아니에요.\n예) https://docs.google.com/spreadsheets/d/…/edit'));
    }
    final gid = RegExp(r'[#&?]gid=(\d+)').firstMatch(url)?.group(1);
    final exportUrl = Uri.parse(
        'https://docs.google.com/spreadsheets/d/${idMatch.group(1)}/export'
        '?format=csv${gid != null ? '&gid=$gid' : ''}');
    final http.Response res;
    try {
      res = await http.get(exportUrl);
    } catch (_) {
      throw SheetException(kIsWeb
          ? tr('웹 브라우저에서는 구글 시트 링크로 바로 불러오지 못할 수 있어요.\n구글 시트에서 파일 → 다운로드 → Microsoft Excel(.xlsx)로 받은 뒤 "파일 선택"으로 올려 주세요.')
          : tr('시트를 불러오지 못했어요. 인터넷 연결을 확인해 주세요.'));
    }
    final body = utf8.decode(res.bodyBytes, allowMalformed: true);
    final looksHtml = body.trimLeft().startsWith('<') ||
        (res.headers['content-type'] ?? '').contains('text/html');
    if (res.statusCode != 200 || looksHtml) {
      throw SheetException(tr('시트를 열 수 없어요.\n구글 시트에서 공유 → "링크가 있는 모든 사용자"(뷰어)로 바꿔 주세요.'));
    }
    return parseCsv(body);
  }

  /// 파일(xlsx 또는 csv) → 표
  static List<List<String>> fromFile(String fileName, Uint8List bytes) {
    final name = fileName.toLowerCase();
    if (name.endsWith('.xlsx')) return parseXlsx(bytes);
    if (name.endsWith('.csv')) {
      try {
        return parseCsv(utf8.decode(bytes));
      } on FormatException {
        throw SheetException(tr('CSV 글자가 깨져요. 엑셀에서 "CSV UTF-8"로 저장하거나 xlsx 파일을 그대로 올려 주세요.'));
      }
    }
    if (name.endsWith('.xls')) {
      throw SheetException(tr('예전 엑셀 형식(.xls)은 안 돼요. 엑셀에서 "다른 이름으로 저장 → Excel 통합 문서(.xlsx)"로 저장해 주세요.'));
    }
    throw SheetException(tr('xlsx 또는 csv 파일만 불러올 수 있어요.'));
  }

  // ───────── CSV ─────────

  /// 따옴표·쉼표·줄바꿈을 처리하는 CSV 파서
  static List<List<String>> parseCsv(String text) {
    if (text.startsWith('﻿')) text = text.substring(1);
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;
    var hasField = false; // 현재 행에 읽은 내용이 있는지
    var i = 0;
    final n = text.length;
    while (i < n) {
      final c = text[i];
      if (inQuotes) {
        if (c == '"') {
          if (i + 1 < n && text[i + 1] == '"') {
            field.write('"');
            i += 2;
            continue;
          }
          inQuotes = false;
          i++;
          continue;
        }
        field.write(c);
        i++;
        continue;
      }
      if (c == '"') {
        inQuotes = true;
        hasField = true;
      } else if (c == ',') {
        row.add(field.toString());
        field.clear();
        hasField = true;
      } else if (c == '\r') {
        // 무시
      } else if (c == '\n') {
        row.add(field.toString());
        field.clear();
        rows.add(row);
        row = <String>[];
        hasField = false;
      } else {
        field.write(c);
        hasField = true;
      }
      i++;
    }
    if (hasField || row.isNotEmpty) {
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }

  // ───────── XLSX ─────────

  static String _unescape(String s) => s
      .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'),
          (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
      .replaceAllMapped(RegExp(r'&#(\d+);'),
          (m) => String.fromCharCode(int.parse(m.group(1)!)))
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  static final _tRe =
      RegExp(r'<(?:\w+:)?t\b[^>]*>(.*?)</(?:\w+:)?t>', dotAll: true);
  static final _siRe =
      RegExp(r'<(?:\w+:)?si\b[^>]*>(.*?)</(?:\w+:)?si>', dotAll: true);
  static final _sheetRe = RegExp(r'<(?:\w+:)?sheet\b([^>]*?)/?>', dotAll: true);
  static final _relRe =
      RegExp(r'<(?:\w+:)?Relationship\b([^>]*?)/?>', dotAll: true);
  static final _rowRe = RegExp(
      r'<(?:\w+:)?row\b([^>]*?)(?:/>|>(.*?)</(?:\w+:)?row>)',
      dotAll: true);
  static final _cellRe = RegExp(
      r'<(?:\w+:)?c\b([^>]*?)(?:/>|>(.*?)</(?:\w+:)?c>)',
      dotAll: true);
  static final _vRe =
      RegExp(r'<(?:\w+:)?v\b[^>]*>(.*?)</(?:\w+:)?v>', dotAll: true);

  static String? _attr(String attrs, String name) {
    final m = RegExp('(?:^|\\s)${RegExp.escape(name)}="([^"]*)"')
        .firstMatch(attrs);
    return m == null ? null : _unescape(m.group(1)!);
  }

  static int _colIndex(String ref) {
    final letters = RegExp(r'[A-Z]+').firstMatch(ref)?.group(0) ?? 'A';
    var n = 0;
    for (final ch in letters.codeUnits) {
      n = n * 26 + (ch - 64);
    }
    return n - 1;
  }

  /// 100.0 → "100", 72.5 → "72.5", 5.0000000001 → "5"
  static String _fmtNumber(String s) {
    final d = double.tryParse(s);
    if (d == null) return s;
    if ((d - d.roundToDouble()).abs() < 1e-9) return d.round().toString();
    var t = d.toStringAsFixed(6);
    t = t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return t;
  }

  /// 엑셀(xlsx) → 표. '프로그램' 시트가 있으면 그 시트, 없으면 첫 시트
  static List<List<String>> parseXlsx(Uint8List bytes,
      {String preferSheet = '프로그램'}) { // i18n-ignore
    final Archive zip;
    try {
      zip = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw SheetException(tr('엑셀 파일을 열 수 없어요. 파일이 손상됐는지 확인해 주세요.'));
    }
    String? read(String name) {
      final f = zip.findFile(name);
      if (f == null) return null;
      return utf8.decode(f.content as List<int>, allowMalformed: true);
    }

    final shared = <String>[];
    final ss = read('xl/sharedStrings.xml');
    if (ss != null) {
      for (final si in _siRe.allMatches(ss)) {
        shared.add(_tRe
            .allMatches(si.group(1)!)
            .map((t) => _unescape(t.group(1)!))
            .join());
      }
    }

    final sheets = _sheetRe
        .allMatches(read('xl/workbook.xml') ?? '')
        .map((m) => (_attr(m.group(1)!, 'name'), _attr(m.group(1)!, 'r:id')))
        .toList();
    final rels = <String, String>{};
    for (final m in _relRe.allMatches(read('xl/_rels/workbook.xml.rels') ?? '')) {
      final id = _attr(m.group(1)!, 'Id');
      final target = _attr(m.group(1)!, 'Target');
      if (id != null && target != null) rels[id] = target;
    }
    final preferred = sheets.where((s) => s.$1 == preferSheet).toList();
    final chosen = preferred.isNotEmpty ? preferred : sheets;
    String? target;
    if (chosen.isNotEmpty && rels.containsKey(chosen.first.$2)) {
      final t = rels[chosen.first.$2]!;
      target = t.startsWith('/') ? t.substring(1) : 'xl/$t';
    }
    if (target == null || zip.findFile(target) == null) {
      target = 'xl/worksheets/sheet1.xml';
    }
    final xml = read(target) ?? '';

    final rows = <List<String>>[];
    for (final rm in _rowRe.allMatches(xml)) {
      final r = _attr(rm.group(1)!, 'r');
      final rowIdx = r != null ? int.parse(r) - 1 : rows.length;
      while (rows.length < rowIdx) {
        rows.add(<String>[]);
      }
      final cells = <String>[];
      for (final cm in _cellRe.allMatches(rm.group(2) ?? '')) {
        final attrs = cm.group(1)!;
        final body = cm.group(2) ?? '';
        final ref = _attr(attrs, 'r');
        final col = ref != null ? _colIndex(ref) : cells.length;
        final type = _attr(attrs, 't');
        var value = '';
        if (type == 'inlineStr') {
          value = _tRe.allMatches(body).map((t) => _unescape(t.group(1)!)).join();
        } else {
          final vm = _vRe.firstMatch(body);
          final raw = vm == null ? '' : _unescape(vm.group(1)!);
          if (type == 's') {
            final idx = int.tryParse(raw);
            value = (idx != null && idx < shared.length) ? shared[idx] : '';
          } else if (type == 'str' || type == 'b' || type == 'e') {
            value = raw;
          } else {
            value = raw.isEmpty ? '' : _fmtNumber(raw);
          }
        }
        while (cells.length < col) {
          cells.add('');
        }
        cells.add(value);
      }
      rows.add(cells);
    }
    return rows;
  }

  // ───────── 제목 줄 ─────────

  static const _headers = <String, List<String>>{
    'week': ['주차', '주', 'week', 'w'], // i18n-ignore
    'day': ['요일', 'day', '일차'], // i18n-ignore
    'title': ['일차이름', '일차 이름', '세션', '세션이름', '부위', 'title'], // i18n-ignore
    'order': ['순서', 'no', '번호'], // i18n-ignore
    'name': ['종목', '운동', '종목명', 'exercise'], // i18n-ignore
    'sets': ['세트', 'sets', 'set'], // i18n-ignore
    'reps': ['횟수', '반복', 'reps', 'rep'], // i18n-ignore
    'weight': ['무게', '무게(kg)', '중량', 'kg', 'weight'], // i18n-ignore
    'percent': ['%1rm', '1rm%', '1rm(%)', '%', '퍼센트', '강도(%)'], // i18n-ignore
    'rpe': ['rpe', '체감강도'], // i18n-ignore
    'rest': ['휴식', '휴식(초)', 'rest', '쉬는시간'], // i18n-ignore
    'memo': ['메모', '비고', 'note', 'memo', '코멘트'], // i18n-ignore
    // 추가 지표 (있으면 그 종목에 지표가 자동으로 켜져요)
    'rir': ['rir', '남은횟수'], // i18n-ignore
    'tempo': ['템포', 'tempo'], // i18n-ignore
    'format': ['방식', '형식', 'format', 'type'], // i18n-ignore
    'time': ['시간', '시간(분)', '제한시간', 'time', 'timecap'], // i18n-ignore
    'rounds': ['라운드', 'rounds', 'round', 'rd'], // i18n-ignore
    'distance': ['거리', '거리(m)', 'distance'], // i18n-ignore
    'calories': ['칼로리', '칼로리(kcal)', 'kcal', 'calories', 'cal'], // i18n-ignore
    'height': ['높이', '높이(cm)', 'height', '박스높이'], // i18n-ignore
  };

  /// 방식 글자 → 저장 값 (AMRAP / EMOM / For Time)
  static String? parseFormat(String s) {
    final t = _norm(s).replaceAll('-', '').replaceAll('_', '');
    if (t.isEmpty) return null;
    if (t.contains('amrap')) return 'amrap';
    if (t.contains('emom') || t.contains('매분')) return 'emom'; // i18n-ignore
    if (t.contains('fortime') || t == 'ft' || t.contains('포타임') || t.contains('최대한빨리')) return 'fortime'; // i18n-ignore
    throw const FormatException();
  }

  static String _norm(String? s) =>
      (s ?? '').replaceAll(RegExp(r'\s+'), '').toLowerCase();

  static Map<String, int> _mapHeader(List<String> row) {
    final cols = <String, int>{};
    for (var idx = 0; idx < row.length; idx++) {
      final h = _norm(row[idx]);
      if (h.isEmpty) continue;
      for (final entry in _headers.entries) {
        if (cols.containsKey(entry.key)) continue;
        if (entry.value.map(_norm).contains(h)) {
          cols[entry.key] = idx;
          break;
        }
      }
    }
    return cols;
  }

  // ───────── 값 해석 ─────────

  static const _dayWords = {
    '월': 1, '화': 2, '수': 3, '목': 4, '금': 5, '토': 6, '일': 7, // i18n-ignore
    'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6, 'sun': 7,
  };

  static int? parseDay(String s) {
    final t = _norm(s);
    if (t.isEmpty) return null;
    final m = RegExp(r'^(\d+)(일차)?$').firstMatch(t); // i18n-ignore
    if (m != null) {
      final v = int.parse(m.group(1)!);
      return (v >= 1 && v <= 7) ? v : null;
    }
    final t2 = t.replaceAll(tr('요일'), '');
    if (_dayWords.containsKey(t2)) return _dayWords[t2];
    if (t2.length >= 3 && _dayWords.containsKey(t2.substring(0, 3))) {
      return _dayWords[t2.substring(0, 3)];
    }
    return null;
  }

  static int? parseWeek(String s) {
    final t = _norm(s);
    if (t.isEmpty) return null;
    final m = RegExp(r'^w?(\d+)(주|주차|week)?$').firstMatch(t); // i18n-ignore
    if (m == null) return null;
    final v = int.parse(m.group(1)!);
    return v >= 1 ? v : null;
  }

  static String _cleanNum(String s) => _norm(s)
      .replaceAll(',', '.')
      .replaceFirst(RegExp(r'(kg|회|세트|%|초|sec|s|kcal|cal|cm|m|라운드|rounds|round)$'), ''); // i18n-ignore

  /// 빈칸이면 null, 숫자가 아니면 FormatException
  static double? parseDouble(String s) {
    final t = _cleanNum(s);
    if (t.isEmpty) return null;
    final d = double.tryParse(t);
    if (d == null) throw const FormatException();
    return d;
  }

  static int? parseInt(String s) {
    final d = parseDouble(s);
    if (d == null) return null;
    if (d != d.roundToDouble()) throw const FormatException();
    return d.toInt();
  }

  /// 75% / 0.75 / 75 → 75
  static double? parsePercent(String s) {
    final d = parseDouble(s);
    if (d == null) return null;
    if (d > 0 && d <= 1.5) {
      return double.parse((d * 100).toStringAsFixed(4));
    }
    return d;
  }

  /// 180 / 3분 / 1분30초 / 90초 / 2:30 → 초
  static int? parseRest(String s) {
    final t = _norm(s);
    if (t.isEmpty) return null;
    final colon = RegExp(r'^(\d+):(\d{1,2})$').firstMatch(t);
    if (colon != null) {
      return int.parse(colon.group(1)!) * 60 + int.parse(colon.group(2)!);
    }
    final kor = RegExp(r'^(?:(\d+)분)?(?:(\d+)초)?$').firstMatch(t); // i18n-ignore
    if (kor != null && (kor.group(1) != null || kor.group(2) != null)) {
      return int.parse(kor.group(1) ?? '0') * 60 + int.parse(kor.group(2) ?? '0');
    }
    return parseInt(s);
  }

  // ───────── 표 → 프로그램 ─────────

  static SheetImportResult importRows(List<List<String>> rows) {
    int? headerIdx;
    for (var i = 0; i < rows.length && i < 30; i++) {
      if (_mapHeader(rows[i]).containsKey('name')) {
        headerIdx = i;
        break;
      }
    }
    if (headerIdx == null) {
      return SheetImportResult(days: [], errors: [
        tr('"종목" 열을 찾지 못했어요. 양식의 제목 줄(주차·요일·종목 …)을 확인해 주세요.')
      ]);
    }
    final cols = _mapHeader(rows[headerIdx]);
    const names = {'week': '주차', 'day': '요일'}; // i18n-ignore
    final missing = ['week', 'day'].where((k) => !cols.containsKey(k)).toList();
    if (missing.isNotEmpty) {
      return SheetImportResult(
        days: [],
        errors: [for (final k in missing) tr('"{0}" 열이 없어요.', [tr(names[k]!)])],
        headerRow: headerIdx + 1,
      );
    }

    String get(List<String> r, String key) {
      final idx = cols[key];
      if (idx == null || idx >= r.length) return '';
      return r[idx].trim();
    }

    final days = <String, ProgramDay>{}; // 'week-day' → 일차 (시트 순서 유지)
    final errors = <String>[];
    int? curWeek;
    int? curDay;
    var curTitle = '';

    for (var i = headerIdx + 1; i < rows.length; i++) {
      final r = rows[i];
      final line = i + 1; // 시트의 행 번호
      if (!r.any((c) => c.trim().isNotEmpty)) continue;

      final wRaw = get(r, 'week');
      final dRaw = get(r, 'day');
      if (wRaw.isNotEmpty) {
        final w = parseWeek(wRaw);
        if (w == null) {
          errors.add(tr('{0}행: 주차 "{1}"를 알 수 없어요.', [line, wRaw]));
          continue;
        }
        if (w != curWeek) curTitle = '';
        curWeek = w;
      }
      if (dRaw.isNotEmpty) {
        final d = parseDay(dRaw);
        if (d == null) {
          errors.add(tr('{0}행: 요일 "{1}"를 알 수 없어요. (월~일 또는 1~7)', [line, dRaw]));
          continue;
        }
        if (d != curDay) curTitle = '';
        curDay = d;
      }
      final tRaw = get(r, 'title');
      if (tRaw.isNotEmpty) curTitle = tRaw;

      final name = get(r, 'name');
      if (name.isEmpty) continue; // 종목 없는 줄은 건너뜀
      if (curWeek == null || curDay == null) {
        errors.add(tr('{0}행: 주차·요일이 비어 있어요.', [line]));
        continue;
      }

      final ex = ProgramExercise(name: name, memo: get(r, 'memo'));
      var reps = get(r, 'reps');
      if (reps.endsWith('회')) reps = reps.substring(0, reps.length - 1).trim(); // i18n-ignore
      ex.reps = reps;

      String label = '';
      String raw = '';
      try {
        label = tr('세트');
        raw = get(r, 'sets');
        ex.sets = parseInt(raw);
        label = tr('무게');
        raw = get(r, 'weight');
        ex.weightKg = parseDouble(raw);
        label = '%1RM';
        raw = get(r, 'percent');
        ex.percent1rm = parsePercent(raw);
        label = 'RPE';
        raw = get(r, 'rpe');
        ex.rpe = parseDouble(raw);
        label = tr('휴식');
        raw = get(r, 'rest');
        ex.restSec = parseRest(raw);
        // 추가 지표: 값이 있는 열만 그 종목에 켬
        void put(String key, Object? v) {
          if (v == null) return;
          ex.setMetricOn(key, true);
          ex.setMetric(key, v);
        }

        label = 'RIR';
        raw = get(r, 'rir');
        put('rir', parseDouble(raw));
        label = tr('템포');
        raw = get(r, 'tempo');
        put('tempo', raw.isEmpty ? null : (raw.length > 20 ? raw.substring(0, 20) : raw));
        label = tr('방식');
        raw = get(r, 'format');
        put('format', parseFormat(raw));
        label = tr('시간');
        raw = get(r, 'time');
        if (raw.isNotEmpty) {
          final sec = parseClock(raw);
          if (sec == null) throw const FormatException();
          put('time_sec', sec);
        }
        label = tr('라운드');
        raw = get(r, 'rounds');
        put('rounds', parseInt(raw));
        label = tr('거리');
        raw = get(r, 'distance');
        put('distance_m', parseDouble(raw));
        label = tr('칼로리');
        raw = get(r, 'calories');
        put('calories', parseInt(raw));
        label = tr('높이');
        raw = get(r, 'height');
        put('height_cm', parseDouble(raw));
      } on FormatException {
        errors.add(tr('{0}행: {1} "{2}"를 숫자로 읽지 못했어요.', [line, label, raw]));
        continue;
      }

      final key = '$curWeek-$curDay';
      final day = days.putIfAbsent(
          key, () => ProgramDay(week: curWeek!, day: curDay!));
      if (curTitle.isNotEmpty) day.title = curTitle;
      day.exercises.add(ex);
    }

    final list = days.values.toList()
      ..sort((a, b) =>
          a.week != b.week ? a.week.compareTo(b.week) : a.day.compareTo(b.day));
    return SheetImportResult(
        days: list, errors: errors, headerRow: headerIdx + 1);
  }
}
