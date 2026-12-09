"""xlsx 읽기 (Dart lib/services/sheet_import.dart 의 _XlsxReader 와 같은 정규식·순서)"""
import re, zipfile, io, html

def unescape(s):
    s = re.sub(r'&#x([0-9a-fA-F]+);', lambda m: chr(int(m.group(1), 16)), s)
    s = re.sub(r'&#(\d+);', lambda m: chr(int(m.group(1))), s)
    return s.replace('&lt;', '<').replace('&gt;', '>').replace('&quot;', '"').replace('&apos;', "'").replace('&amp;', '&')

T_RE = re.compile(r'<(?:\w+:)?t\b[^>]*>(.*?)</(?:\w+:)?t>', re.S)
SI_RE = re.compile(r'<(?:\w+:)?si\b[^>]*>(.*?)</(?:\w+:)?si>', re.S)
SHEET_RE = re.compile(r'<(?:\w+:)?sheet\b([^>]*?)/?>', re.S)
REL_RE = re.compile(r'<(?:\w+:)?Relationship\b([^>]*?)/?>', re.S)
ROW_RE = re.compile(r'<(?:\w+:)?row\b([^>]*?)(?:/>|>(.*?)</(?:\w+:)?row>)', re.S)
CELL_RE = re.compile(r'<(?:\w+:)?c\b([^>]*?)(?:/>|>(.*?)</(?:\w+:)?c>)', re.S)
V_RE = re.compile(r'<(?:\w+:)?v\b[^>]*>(.*?)</(?:\w+:)?v>', re.S)

def attr(attrs, name):
    m = re.search(r'(?:^|\s)' + re.escape(name) + r'="([^"]*)"', attrs)
    return unescape(m.group(1)) if m else None

def col_index(ref):
    letters = re.match(r'[A-Z]+', ref).group(0)
    n = 0
    for ch in letters:
        n = n * 26 + (ord(ch) - 64)
    return n - 1

def fmt_number(s):
    try:
        d = float(s)
    except ValueError:
        return s
    if abs(d - round(d)) < 1e-9:
        return str(int(round(d)))
    t = f'{d:.6f}'.rstrip('0').rstrip('.')
    return t

def read_xlsx(data, prefer='프로그램'):
    z = zipfile.ZipFile(io.BytesIO(data))
    names = set(z.namelist())
    read = lambda n: z.read(n).decode('utf-8') if n in names else None
    shared = []
    ss = read('xl/sharedStrings.xml')
    if ss:
        for si in SI_RE.findall(ss):
            shared.append(''.join(unescape(t) for t in T_RE.findall(si)))
    # 시트 고르기: 이름이 '프로그램'인 시트, 없으면 첫 시트
    wb = read('xl/workbook.xml') or ''
    sheets = [(attr(a, 'name'), attr(a, 'r:id')) for a in SHEET_RE.findall(wb)]
    rels = {attr(a, 'Id'): attr(a, 'Target') for a in REL_RE.findall(read('xl/_rels/workbook.xml.rels') or '')}
    target = None
    chosen = [s for s in sheets if s[0] == prefer] or sheets
    if chosen and chosen[0][1] in rels:
        t = rels[chosen[0][1]]
        target = t.lstrip('/') if t.startswith('/') else 'xl/' + t
    if target not in names:
        target = 'xl/worksheets/sheet1.xml'
    xml = read(target) or ''
    rows = []
    for row_attrs, row_body in ROW_RE.findall(xml):
        r = attr(row_attrs, 'r')
        row_idx = int(r) - 1 if r else len(rows)
        while len(rows) < row_idx:
            rows.append([])
        cells = []
        for c_attrs, c_body in CELL_RE.findall(row_body or ''):
            ref = attr(c_attrs, 'r')
            col = col_index(ref) if ref else len(cells)
            typ = attr(c_attrs, 't')
            val = ''
            if typ == 'inlineStr':
                val = ''.join(unescape(t) for t in T_RE.findall(c_body or ''))
            else:
                m = V_RE.search(c_body or '')
                raw = unescape(m.group(1)) if m else ''
                if typ == 's':
                    val = shared[int(raw)] if raw.isdigit() and int(raw) < len(shared) else ''
                elif typ in ('str', 'b', 'e'):
                    val = raw
                else:
                    val = fmt_number(raw) if raw else ''
            while len(cells) < col:
                cells.append('')
            cells.append(val)
        rows.append(cells)
    return rows
