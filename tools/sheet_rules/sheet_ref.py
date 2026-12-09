"""시트 → 프로그램 변환 규칙 (Dart 구현의 기준이 되는 파이썬 버전)
Dart의 lib/services/sheet_import.dart 와 같은 규칙으로 동작해야 한다.
"""
import re

# ───────── CSV ─────────
def parse_csv(text):
    """따옴표·쉼표·줄바꿈을 처리하는 CSV 파서"""
    if text.startswith('﻿'):
        text = text[1:]
    rows, row, field = [], [], []
    i, n, in_q = 0, len(text), False
    while i < n:
        c = text[i]
        if in_q:
            if c == '"':
                if i + 1 < n and text[i + 1] == '"':
                    field.append('"'); i += 2; continue
                in_q = False; i += 1; continue
            field.append(c); i += 1; continue
        if c == '"':
            in_q = True
        elif c == ',':
            row.append(''.join(field)); field = []
        elif c == '\r':
            pass
        elif c == '\n':
            row.append(''.join(field)); field = []
            rows.append(row); row = []
        else:
            field.append(c)
        i += 1
    if field or row:
        row.append(''.join(field)); rows.append(row)
    return rows

# ───────── 헤더 ─────────
HEADERS = {
    'week':    ['주차', '주', 'week', 'w'],
    'day':     ['요일', 'day', '일차'],
    'title':   ['일차이름', '일차 이름', '세션', '세션이름', '부위', 'title'],
    'order':   ['순서', 'no', '번호'],
    'name':    ['종목', '운동', '종목명', 'exercise'],
    'sets':    ['세트', 'sets', 'set'],
    'reps':    ['횟수', '반복', 'reps', 'rep'],
    'weight':  ['무게', '무게(kg)', '중량', 'kg', 'weight'],
    'percent': ['%1rm', '1rm%', '1rm(%)', '%', '퍼센트', '강도(%)'],
    'rpe':     ['rpe', '체감강도'],
    'rest':    ['휴식', '휴식(초)', 'rest', '쉬는시간'],
    'memo':    ['메모', '비고', 'note', 'memo', '코멘트'],
}

def norm(s):
    return re.sub(r'\s+', '', (s or '')).lower()

def map_header(row):
    cols = {}
    for idx, cell in enumerate(row):
        h = norm(cell)
        if not h:
            continue
        for key, names in HEADERS.items():
            if key in cols:
                continue
            if h in [norm(x) for x in names]:
                cols[key] = idx
                break
    return cols

# ───────── 값 해석 ─────────
DAY_WORDS = {'월': 1, '화': 2, '수': 3, '목': 4, '금': 5, '토': 6, '일': 7,
             'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6, 'sun': 7}

def parse_day(s):
    t = norm(s)
    if not t:
        return None
    m = re.fullmatch(r'(\d+)(일차)?', t)
    if m:
        v = int(m.group(1))
        return v if 1 <= v <= 7 else None
    t2 = t.replace('요일', '')
    if t2 in DAY_WORDS:
        return DAY_WORDS[t2]
    if len(t2) >= 3 and t2[:3] in DAY_WORDS:
        return DAY_WORDS[t2[:3]]
    return None

def parse_week(s):
    t = norm(s)
    if not t:
        return None
    m = re.fullmatch(r'w?(\d+)(주|주차|week)?', t)
    if m:
        v = int(m.group(1))
        return v if v >= 1 else None
    return None

def clean_num(s):
    t = norm(s).replace(',', '.')
    t = re.sub(r'(kg|회|세트|%|초|sec|s)$', '', t)
    return t

def parse_double(s):
    t = clean_num(s)
    if not t:
        return None
    try:
        return float(t)
    except ValueError:
        return 'ERR'

def parse_int(s):
    d = parse_double(s)
    if d is None or d == 'ERR':
        return d
    if d != int(d):
        return 'ERR'
    return int(d)

def parse_percent(s):
    d = parse_double(s)
    if d is None or d == 'ERR':
        return d
    return round(d * 100, 4) if 0 < d <= 1.5 else d

def parse_rest(s):
    t = norm(s)
    if not t:
        return None
    m = re.fullmatch(r'(\d+):(\d{1,2})', t)               # 2:30
    if m:
        return int(m.group(1)) * 60 + int(m.group(2))
    m = re.fullmatch(r'(?:(\d+)분)?(?:(\d+)초)?', t)        # 3분 / 1분30초 / 90초
    if m and (m.group(1) or m.group(2)):
        return int(m.group(1) or 0) * 60 + int(m.group(2) or 0)
    return parse_int(s)

def fmt(v):
    """소수점 .0 제거"""
    if isinstance(v, float) and v == int(v):
        return int(v)
    return v

# ───────── 변환 ─────────
def import_rows(rows):
    """반환: {'days': {(week, day): {'title':..., 'exercises':[...]}}, 'errors': [...], 'header_row': n}"""
    header_idx = None
    for i, r in enumerate(rows[:30]):
        cols = map_header(r)
        if 'name' in cols:
            header_idx = i
            break
    if header_idx is None:
        return {'days': {}, 'errors': ['"종목" 열을 찾지 못했어요. 양식의 첫 줄(제목 줄)을 확인해 주세요.'], 'header_row': None}
    cols = map_header(rows[header_idx])
    missing = [k for k in ('week', 'day') if k not in cols]
    if missing:
        names = {'week': '주차', 'day': '요일'}
        return {'days': {}, 'errors': [f'"{names[k]}" 열이 없어요.' for k in missing], 'header_row': header_idx + 1}

    def get(r, key):
        idx = cols.get(key)
        if idx is None or idx >= len(r):
            return ''
        return (r[idx] or '').strip()

    days, errors = {}, []
    cur_week = cur_day = None
    cur_title = ''
    for i in range(header_idx + 1, len(rows)):
        r = rows[i]
        line = i + 1  # 시트의 행 번호
        if not any((c or '').strip() for c in r):
            continue
        w_raw, d_raw = get(r, 'week'), get(r, 'day')
        if w_raw:
            w = parse_week(w_raw)
            if w is None:
                errors.append(f'{line}행: 주차 "{w_raw}"를 알 수 없어요.'); continue
            if w != cur_week:
                cur_title = ''
            cur_week = w
        if d_raw:
            d = parse_day(d_raw)
            if d is None:
                errors.append(f'{line}행: 요일 "{d_raw}"를 알 수 없어요. (월~일 또는 1~7)'); continue
            if d != cur_day:
                cur_title = ''
            cur_day = d
        t_raw = get(r, 'title')
        if t_raw:
            cur_title = t_raw
        name = get(r, 'name')
        if not name:
            continue  # 종목 없는 줄(제목만 있는 줄 등)은 건너뜀
        if cur_week is None or cur_day is None:
            errors.append(f'{line}행: 주차·요일이 비어 있어요.'); continue

        ex = {'name': name, 'reps': get(r, 'reps'), 'memo': get(r, 'memo')}
        bad = False
        for key, fn, label in (('sets', parse_int, '세트'), ('weight', parse_double, '무게'),
                               ('percent', parse_percent, '%1RM'), ('rpe', parse_double, 'RPE'),
                               ('rest', parse_rest, '휴식')):
            raw = get(r, key)
            v = fn(raw)
            if v == 'ERR':
                errors.append(f'{line}행: {label} "{raw}"를 숫자로 읽지 못했어요.'); bad = True; break
            ex[key] = fmt(v) if v is not None else None
        if bad:
            continue
        if ex['reps'].endswith('회'):
            ex['reps'] = ex['reps'][:-1].strip()
        dd = days.setdefault((cur_week, cur_day), {'title': '', 'exercises': []})
        if cur_title:
            dd['title'] = cur_title
        dd['exercises'].append(ex)
    return {'days': days, 'errors': errors, 'header_row': header_idx + 1}
