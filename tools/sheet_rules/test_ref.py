from sheet_ref import *

results = []
def check(name, cond, detail=''):
    results.append((bool(cond), name, detail))

# CSV 파서
rows = parse_csv('﻿주차,요일,종목,메모\r\n1,월,"백스쿼트","무릎, 바깥으로"\n1,월,"벤치 ""포즈""",\n')
check('CSV: BOM 제거 + CRLF', rows[0][0] == '주차', rows[0])
check('CSV: 따옴표 안의 쉼표', rows[1][3] == '무릎, 바깥으로', rows[1])
check('CSV: 따옴표 이스케이프', rows[2][2] == '벤치 "포즈"', rows[2])
check('CSV: 끝 빈칸 유지', len(rows[2]) == 4, rows[2])
check('CSV: 마지막 줄바꿈 뒤 빈 행 없음', len(rows) == 3, len(rows))
rows = parse_csv('a,"여러\n줄"\nb,c')
check('CSV: 따옴표 안 줄바꿈', rows[0][1] == '여러\n줄' and rows[1] == ['b', 'c'], rows)

# 값 해석
check('요일: 월/수요일/금/3/Tue', [parse_day(x) for x in ['월', '수요일', '금', '3', 'Tue', 'friday']] == [1, 3, 5, 3, 2, 5])
check('요일: 잘못된 값', parse_day('8') is None and parse_day('아무') is None)
check('주차: 1/W2/3주/4주차', [parse_week(x) for x in ['1', 'W2', '3주', '4주차', 'w5']] == [1, 2, 3, 4, 5])
check('숫자: 100kg / 72,5 / 5세트', parse_double('100kg') == 100 and parse_double('72,5') == 72.5 and parse_int('5세트') == 5)
check('숫자: 잘못된 값은 오류', parse_double('많이') == 'ERR' and parse_int('2.5') == 'ERR')
check('%1RM: 75% / 0.75 / 80', parse_percent('75%') == 75 and parse_percent('0.75') == 75 and parse_percent('80') == 80)
check('휴식: 180 / 3분 / 1분30초 / 2:30 / 90초', [parse_rest(x) for x in ['180', '3분', '1분30초', '2:30', '90초']] == [180, 180, 90, 150, 90])

# 전체 변환 (양식 예시와 같은 모양)
sheet = [
    ['언리미티드 핏 프로그램 양식', '', '', '', '', '', '', '', '', '', '', ''],
    ['주차', '요일', '일차 이름', '순서', '종목', '세트', '횟수', '무게(kg)', '%1RM', 'RPE', '휴식(초)', '메모'],
    ['1', '월', '하체', '1', '백스쿼트', '5', '5', '100', '75%', '8', '180', '무릎 바깥'],
    ['', '', '', '2', '루마니안 데드리프트', '3', '8-10', '80', '', '7', '2분', ''],
    ['', '수', '상체', '1', '벤치프레스', '5', '5회', '70', '0.7', '', '2:30', ''],
    ['', '', '', '', '', '', '', '', '', '', '', ''],
    ['', '금', '', '1', '데드리프트', '3', '3', '140', '', '8.5', '', ''],
    ['2', '월', '하체', '1', '백스쿼트', '5', '5', '105', '', '', '', ''],
    ['2', '월', '', '2', '레그프레스', '많이', '10', '', '', '', '', ''],
    ['', '토요일', '', '', '', '', '', '', '', '', '', ''],
    ['3', '9', '', '', '스쿼트', '', '', '', '', '', '', ''],
]
res = import_rows(sheet)
d = res['days']
check('헤더 줄 자동 찾기 (2행)', res['header_row'] == 2, res['header_row'])
check('주차·요일 개수', sorted(d.keys()) == [(1, 1), (1, 3), (1, 5), (2, 1)], sorted(d.keys()))
check('빈 주차·요일은 위 행을 이어받음', len(d[(1, 1)]['exercises']) == 2, d[(1, 1)])
check('일차 이름', d[(1, 1)]['title'] == '하체' and d[(1, 3)]['title'] == '상체', '')
check('요일 바뀌면 일차 이름 초기화', d[(1, 5)]['title'] == '', d[(1, 5)])
e = d[(1, 1)]['exercises'][0]
check('종목 값 해석', (e['name'], e['sets'], e['reps'], e['weight'], e['percent'], e['rpe'], e['rest'], e['memo']) ==
      ('백스쿼트', 5, '5', 100, 75, 8, 180, '무릎 바깥'), e)
e2 = d[(1, 1)]['exercises'][1]
check('범위 횟수·분 단위 휴식', e2['reps'] == '8-10' and e2['rest'] == 120 and e2['percent'] is None, e2)
e3 = d[(1, 3)]['exercises'][0]
check('"5회"→5, 0.7→70%, 2:30→150초', e3['reps'] == '5' and e3['percent'] == 70 and e3['rest'] == 150, e3)
check('소수 RPE', d[(1, 5)]['exercises'][0]['rpe'] == 8.5, d[(1, 5)])
check('잘못된 숫자 행은 건너뛰고 오류 보고', len(d[(2, 1)]['exercises']) == 1 and any('9행: 세트' in x for x in res['errors']), res['errors'])
check('종목 없는 줄은 조용히 건너뜀 (토요일 행)', not any('10행' in x for x in res['errors']), res['errors'])
check('잘못된 요일 오류 (11행)', any('11행: 요일' in x for x in res['errors']), res['errors'])
check('오류는 정확히 2개', len(res['errors']) == 2, res['errors'])

res2 = import_rows([['이름', '나이'], ['a', '1']])
check('종목 열 없으면 안내', res2['errors'] and '종목' in res2['errors'][0], res2)
res3 = import_rows([['종목', '세트'], ['스쿼트', '5']])
check('주차·요일 열 없으면 안내', len(res3['errors']) == 2, res3)
res4 = import_rows([['week', 'day', 'exercise', 'sets', 'reps', 'kg'], ['W1', 'Mon', 'Squat', '5', '5', '100']])
check('영문 헤더도 인식', (1, 1) in res4['days'] and res4['days'][(1, 1)]['exercises'][0]['weight'] == 100, res4)
res5 = import_rows([['주차', '요일', '종목'], ['', '', '스쿼트']])
check('첫 종목에 주차·요일 없으면 오류', res5['errors'] and '2행' in res5['errors'][0], res5)

ok = sum(r[0] for r in results)
for passed, name, detail in results:
    print('✅' if passed else '❌', name, '' if passed else f'→ {detail}')
print(f'\n{ok}/{len(results)} 통과')
