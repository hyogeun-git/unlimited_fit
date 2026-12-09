// 빠진 영어 번역 찾기
//   cd C:\dev\unlimited_fit
//   dart run tools/check_i18n.dart
//
// 1) tr('…') 로 감쌌는데 lib/i18n/strings_en.dart 에 영어가 없는 글자
// 2) tr() 로 감싸지 않은 한국어 글자 (일부러 그대로 둔 줄은 끝에 // i18n-ignore)
import 'dart:io';

final _hangul = RegExp(r'[\uAC00-\uD7A3]');
final _trCall = RegExp(r"""tr\('((?:[^'\\]|\\.)*)'""");
final _dictKey = RegExp(r"""^\s*'((?:[^'\\]|\\.)*)':""", multiLine: true);
final _literal = RegExp(r"'((?:[^'\\\n]|\\.)*)'" '|' r'"((?:[^"\\\n]|\\.)*)"');

void main() {
  final dict = File('lib/i18n/strings_en.dart').readAsStringSync();
  final keys = {for (final m in _dictKey.allMatches(dict)) m.group(1)!};

  final missing = <String>[];
  final unwrapped = <String>[];

  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => !f.path.replaceAll('\\', '/').contains('lib/i18n/'));

  for (final f in files) {
    final lines = f.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final where = '${f.path}:${i + 1}';
      for (final m in _trCall.allMatches(line)) {
        final k = m.group(1)!;
        if (!keys.contains(k)) missing.add("$where  '$k'");
      }
      final code = line.trimLeft();
      if (code.startsWith('//') || line.contains('i18n-ignore')) continue;
      final noComment = _stripComment(line);
      for (final m in _literal.allMatches(noComment)) {
        final text = m.group(1) ?? m.group(2) ?? '';
        if (!_hangul.hasMatch(text)) continue;
        final before = noComment.substring(0, m.start);
        if (before.endsWith('tr(')) continue;
        unwrapped.add('$where  ${m.group(0)}');
      }
    }
  }

  stdout.writeln('== 영어 번역이 없는 글자: ${missing.length}개 ==');
  for (final s in missing) {
    stdout.writeln('  $s');
  }
  stdout.writeln('');
  stdout.writeln('== tr() 로 감싸지 않은 한국어: ${unwrapped.length}개 ==');
  for (final s in unwrapped) {
    stdout.writeln('  $s');
  }
  if (missing.isEmpty && unwrapped.isEmpty) {
    stdout.writeln('모두 번역돼 있어요 ✅');
  }
}

/// 줄 끝 주석(//) 제거 (문자열 안의 // 는 그대로)
String _stripComment(String line) {
  String? q;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (q != null) {
      if (c == '\\') {
        i++;
      } else if (c == q) {
        q = null;
      }
    } else if (c == "'" || c == '"') {
      q = c;
    } else if (c == '/' && i + 1 < line.length && line[i + 1] == '/') {
      return line.substring(0, i);
    }
  }
  return line;
}
