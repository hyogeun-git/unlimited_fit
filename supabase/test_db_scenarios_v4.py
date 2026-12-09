"""v4: 메시지 · 알림 · 요금제 · 테스트 결제 · 커뮤니티 통계 시나리오 테스트"""
import subprocess, sys

PSQL = ["psql", "-h", "/tmp/pg", "-p", "5433", "-U", "postgres", "-d", "uf",
        "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1"]
results = []

def run(sql, uid=None):
    body = (f"begin; set local role authenticated; set local request.jwt.claim.sub = '{uid}'; {sql}; commit;"
            if uid else sql)
    p = subprocess.run(PSQL + ["-c", body], capture_output=True, text=True)
    return p.returncode == 0, (p.stdout + p.stderr).strip()

def value(sql, uid=None):
    ok, out = run(sql, uid)
    if not ok:
        raise RuntimeError(out)
    lines = [l for l in out.splitlines() if l and not l.startswith(("BEGIN", "SET", "COMMIT"))]
    return lines[-1] if lines else ""

def ok_(name, sql, uid=None, contains=None):
    ok, out = run(sql, uid)
    passed = ok and (contains is None or contains in out)
    results.append((passed, name, "" if passed else out))
    return out

def fail_(name, sql, uid=None, contains=None):
    ok, out = run(sql, uid)
    passed = (not ok) and (contains is None or contains in out)
    results.append((passed, name, "" if passed else out))

def eq(name, got, want):
    results.append((got == want, name, f"got={got!r} want={want!r}"))

run("truncate auth.users cascade")
A = value("insert into auth.users(email, raw_user_meta_data) values ('a@t.com','{\"name\":\"김코치\"}') returning id")
B = value("insert into auth.users(email, raw_user_meta_data) values ('b@t.com','{\"name\":\"이선수\"}') returning id")
C = value("insert into auth.users(email, raw_user_meta_data) values ('c@t.com','{\"name\":\"박회원\"}') returning id")
D = value("insert into auth.users(email, raw_user_meta_data) values ('d@t.com','{\"name\":\"최코치\"}') returning id")
value(f"update profiles set coach_enabled=true where id in ('{A}','{D}')")

# ───────── 요금제 ─────────
PL = value("insert into coach_plans(title, price, period_days, description) values ('1개월 온라인 코칭', 99000, 30, '주 3회 피드백') returning id", uid=A)
eq("코치: 요금제 등록", len(PL), 36)
PL_OFF = value("insert into coach_plans(title, price, active) values ('비공개 요금제', 1, false) returning id", uid=A)
PL_D = value("insert into coach_plans(title, price) values ('다른 코치 요금제', 50000) returning id", uid=D)
fail_("남의 이름으로 요금제 등록 불가", f"insert into coach_plans(coach_id, title, price) values ('{A}','가짜',1)", uid=B)
eq("애슬릿: 활성 요금제만 보임", value(f"select count(*) from coach_plans where coach_id='{A}'", uid=B), "1")
eq("코치: 내 비공개 요금제도 보임", value(f"select count(*) from coach_plans where coach_id='{A}'", uid=A), "2")
fail_("음수 가격 거부", "insert into coach_plans(title, price) values ('x', -1)", uid=A)
eq("남의 요금제 수정 불가",
   value(f"with u as (update coach_plans set price=1 where id='{PL}' returning 1) select count(*) from u", uid=B), "0")

# ───────── 신청 + 요금제 ─────────
fail_("다른 코치의 요금제로 신청 불가",
      f"insert into coaching_links(coach_id, athlete_id, plan_id) values ('{A}','{B}','{PL_D}')", uid=B, contains="요금제")
fail_("비공개 요금제로 신청 불가",
      f"insert into coaching_links(coach_id, athlete_id, plan_id) values ('{A}','{B}','{PL_OFF}')", uid=B)
L = value(f"insert into coaching_links(coach_id, athlete_id, plan_id, price, paid_until, message) "
          f"values ('{A}','{B}','{PL}', 1, '2099-12-31', '부탁드려요') returning id||'|'||price||'|'||coalesce(paid_until::text,'null')", uid=B)
lid, price, paid = L.split("|")
eq("가격은 요금제 가격으로 고정 (1원 입력 무시)", price, "99000")
eq("신청 시 이용 기간 임의 지정 불가", paid, "null")

# ───────── 알림: 신청 ─────────
eq("코치에게 '새 코칭 신청' 알림 (코치 모드)",
   value(f"select kind||'/'||mode||'/'||body from notifications where user_id='{A}' order by created_at desc limit 1", uid=A),
   "request/coach/이선수님이 코칭을 신청했어요.")
eq("다른 사람은 그 알림을 못 봄", value("select count(*) from notifications", uid=C), "0")
fail_("앱에서 알림 직접 만들기 불가",
      f"insert into notifications(user_id, kind, title) values ('{B}','x','스팸')", uid=C)
fail_("앱에서 내부 알림 함수 호출 불가",
      f"select public.notify('{B}','x','athlete','스팸',null,null,null)", uid=C, contains="permission denied")

# ───────── 결제 ─────────
fail_("수락 전에는 결제 불가", f"select pay_coaching_test('{lid}')", uid=B, contains="수락한 뒤")
ok_("코치: 수락", f"update coaching_links set status='active' where id='{lid}' returning status", uid=A, contains="active")
eq("애슬릿에게 '수락' 알림",
   value(f"select kind||'/'||body from notifications where user_id='{B}' order by created_at desc limit 1", uid=B),
   "accepted/김코치 코치가 신청을 수락했어요.")
fail_("다른 사람이 대신 결제 불가", f"select pay_coaching_test('{lid}')", uid=C, contains="내 코칭")
fail_("코치가 결제 처리 불가", f"select pay_coaching_test('{lid}')", uid=A, contains="내 코칭")
END1 = value(f"select pay_coaching_test('{lid}')", uid=B)
eq("애슬릿: 테스트 결제 → 오늘부터 30일", END1, value("select (current_date + 29)::text"))
END2 = value(f"select pay_coaching_test('{lid}')", uid=B)
eq("한 번 더 결제하면 기간 연장 (60일)", END2, value("select (current_date + 59)::text"))
eq("결제 기록 2건 (금액 99,000)", value(f"select count(*)||'/'||sum(amount) from payments where link_id='{lid}'", uid=B), "2/198000")
eq("코치: 결제 기록 확인", value(f"select count(*) from payments where coach_id='{A}'", uid=A), "2")
eq("제3자는 결제 기록 못 봄", value("select count(*) from payments", uid=C), "0")
fail_("결제 기록 직접 추가 불가",
      f"insert into payments(link_id, athlete_id, coach_id, amount, period_start, period_end) values ('{lid}','{B}','{A}',0,current_date,current_date)", uid=B)
value(f"update coaching_links set paid_until='2099-12-31', price=1 where id='{lid}'", uid=B)
eq("애슬릿이 이용 기간·가격 직접 수정 불가",
   value(f"select paid_until::text||'/'||price from coaching_links where id='{lid}'", uid=B), f"{END2}/99000")
eq("코치에게 '결제 완료' 알림",
   value(f"select count(*) from notifications where user_id='{A}' and kind='payment'", uid=A), "2")

# ───────── 알림: 프로그램 / 영상 / 피드백 ─────────
P = value(f"insert into programs(athlete_id, title) values ('{B}','4주 블록') returning id", uid=A)
eq("애슬릿에게 '새 프로그램' 알림",
   value(f"select kind||'/'||link_id from notifications where user_id='{B}' and kind='program'", uid=B), f"program/{P}")
DY = value(f"insert into program_days(program_id, week, day) values ('{P}',1,1) returning id", uid=A)
E = value(f"insert into program_exercises(day_id, name, sets) values ('{DY}','백스쿼트',5) returning id", uid=A)
V = value(f"insert into workout_videos(program_id, exercise_id, storage_path, set_no) values ('{P}','{E}','{B}/v.mp4',2) returning id", uid=B)
eq("코치에게 '새 운동 영상' 알림 (종목·세트 포함)",
   value(f"select body||'/'||link_id from notifications where user_id='{A}' and kind='video'", uid=A), f"이선수님 · 백스쿼트 2세트/{V}")
value(f"insert into workout_videos(program_id, exercise_id, kind, parent_id, note) values ('{P}','{E}','feedback','{V}','무릎 방향 확인') returning id", uid=A)
eq("애슬릿에게 '새 피드백' 알림 → 원본 영상으로 연결",
   value(f"select body||'/'||link_id from notifications where user_id='{B}' and kind='feedback'", uid=B),
   f"김코치 코치 · 백스쿼트 · 무릎 방향 확인/{V}")

# ───────── 알림 읽음 ─────────
ok_("내 알림 읽음 표시", f"update notifications set read_at=now() where user_id='{A}' and kind='request' returning id", uid=A)
eq("남의 알림은 읽음 처리 불가",
   value(f"with u as (update notifications set read_at=now() where user_id='{B}' returning 1) select count(*) from u", uid=A), "0")
eq("배지: 코치 모드 안 읽은 알림 수 (결제2 + 영상1)",
   value("select coach_notifications from my_badges()", uid=A), "3")
eq("배지: 애슬릿 모드 안 읽은 알림 수 (수락·프로그램·피드백)",
   value("select athlete_notifications from my_badges()", uid=B), "3")

# ───────── 메시지 ─────────
R = value(f"select get_or_create_room('{A}')", uid=B)
eq("코칭 관계가 있으면 대화방 열기", len(R), 36)
eq("같은 상대면 같은 방 (반대쪽에서 열어도)", value(f"select get_or_create_room('{B}')", uid=A), R)
R2 = value(f"select get_or_create_room('{A}')", uid=C)
eq("코치로 활동 중인 사람에게는 문의 가능", len(R2), 36)
fail_("관계 없는 일반 회원에게는 대화 불가", f"select get_or_create_room('{B}')", uid=C, contains="메시지를 보낼 수")
fail_("나 자신과 대화 불가", f"select get_or_create_room('{C}')", uid=C)
fail_("대화방 직접 만들기 불가", f"insert into chat_rooms(user_a, user_b) values ('{min(B,C)}','{max(B,C)}')", uid=C)
ok_("애슬릿 → 코치 메시지", f"insert into messages(room_id, body) values ('{R}','코치님 내일 스쿼트 무게 질문이요') returning id", uid=B)
ok_("두 번째 메시지", f"insert into messages(room_id, body) values ('{R}','100kg 맞나요?') returning id", uid=B)
fail_("빈 메시지 거부", f"insert into messages(room_id, body) values ('{R}','   ')", uid=B)
fail_("다른 사람 이름으로 메시지 불가", f"insert into messages(room_id, sender_id, body) values ('{R}','{A}','x')", uid=B)
fail_("남의 대화방에 메시지 불가", f"insert into messages(room_id, body) values ('{R}','끼어들기')", uid=C)
eq("남의 대화 내용 못 봄", value(f"select count(*) from messages where room_id='{R}'", uid=C), "0")
eq("대화방 목록: 상대 이름·마지막 메시지·안 읽은 수",
   value(f"select other_name||'/'||last_message||'/'||unread from my_chat_rooms() where room_id='{R}'", uid=A), "이선수/100kg 맞나요?/2")
eq("내가 보낸 메시지는 안 읽음에 안 셈", value(f"select unread from my_chat_rooms() where room_id='{R}'", uid=B), "0")
eq("배지: 안 읽은 메시지 2", value("select unread_messages from my_badges()", uid=A), "2")
ok_("코치: 대화방 읽음 처리",
    f"insert into chat_reads(room_id, user_id, last_read_at) values ('{R}','{A}', now() + interval '1 second') "
    f"on conflict (room_id, user_id) do update set last_read_at=excluded.last_read_at returning room_id", uid=A, contains=R)
eq("읽은 뒤 안 읽은 수 0", value(f"select unread from my_chat_rooms() where room_id='{R}'", uid=A), "0")
fail_("남의 대화방 읽음 기록 불가",
      f"insert into chat_reads(room_id, user_id) values ('{R}','{C}')", uid=C)
ok_("애슬릿 → 코치 새 메시지", f"insert into messages(room_id, body) values ('{R}','하나 더요') returning id", uid=B)
ok_("서버 시각으로 읽음 처리 (mark_room_read)", f"select mark_room_read('{R}')", uid=A)
eq("mark_room_read 후 안 읽은 수 0", value(f"select unread from my_chat_rooms() where room_id='{R}'", uid=A), "0")
fail_("남의 방은 mark_room_read 불가", f"select mark_room_read('{R}')", uid=C)
eq("C의 대화방 목록에는 A와의 방만", value("select count(*) from my_chat_rooms()", uid=C), "1")

# ───────── 커뮤니티 통계 / 종료 ─────────
eq("코치별 코칭 인원 (전체 1, 공개 0)",
   value(f"select active_count||'/'||public_count from coach_stats() where coach_id='{A}'", uid=C), "1/0")
value(f"update coaching_links set is_public=true where id='{lid}'", uid=B)
eq("공개하면 공개 인원 1", value(f"select public_count from coach_stats() where coach_id='{A}'", uid=C), "1")
eq("코치 활동 안 하는 사람은 통계에 없음", value(f"select count(*) from coach_stats() where coach_id='{B}'", uid=C), "0")
ok_("애슬릿: 코칭 종료", f"update coaching_links set status='ended' where id='{lid}' returning status", uid=B, contains="ended")
eq("코치에게 '코칭 종료' 알림",
   value(f"select title from notifications where user_id='{A}' and kind='ended'", uid=A), "코칭이 종료됐어요")
L2 = value(f"insert into coaching_links(coach_id, athlete_id) values ('{D}','{B}') returning id", uid=B)
value(f"update coaching_links set status='ended' where id='{L2}'", uid=B)
eq("신청 취소는 '신청이 취소됐어요' 알림",
   value(f"select title from notifications where user_id='{D}' and kind='ended'", uid=D), "코칭 신청이 취소됐어요")

# ───────── 프로그램 숨기기 (v5) ─────────
ok_("코치: 프로그램 숨기기", f"insert into program_hidden(program_id) values ('{P}') returning program_id", uid=A, contains=P)
eq("코치 숨김 목록에 있음", value("select count(*) from program_hidden", uid=A), "1")
eq("애슬릿에게는 영향 없음 (각자 따로)", value("select count(*) from program_hidden", uid=B), "0")
ok_("애슬릿도 따로 숨기기", f"insert into program_hidden(program_id) values ('{P}') returning program_id", uid=B, contains=P)
fail_("관계없는 사람은 숨기기 불가", f"insert into program_hidden(program_id) values ('{P}')", uid=C)
fail_("남의 이름으로 숨기기 불가", f"insert into program_hidden(program_id, user_id) values ('{P}','{A}')", uid=B)
ok_("숨김 해제", f"delete from program_hidden where program_id='{P}' returning program_id", uid=A, contains=P)
eq("해제해도 애슬릿 숨김은 유지", value("select count(*) from program_hidden", uid=B), "1")

passed = sum(1 for r in results if r[0])
for ok, name, detail in results:
    print(("✅" if ok else "❌"), name, ("" if ok else f"\n     → {str(detail)[:300]}"))
print(f"\n{passed}/{len(results)} 통과")
sys.exit(0 if passed == len(results) else 1)
