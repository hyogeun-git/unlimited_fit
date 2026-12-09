"""v6: 관계 운영 규칙 시나리오 테스트
초대 코드 · 삭제 잠금 · 수정 알림 · 종료 사유 · 종료 후 권한(30일) · 차단 · 문의 설정 · 인원 공개 · 영상 보존
"""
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

def fail_(name, sql, uid=None, contains=None):
    ok, out = run(sql, uid)
    passed = (not ok) and (contains is None or contains in out)
    results.append((passed, name, "" if passed else out))

def eq(name, got, want):
    results.append((got == want, name, f"got={got!r} want={want!r}"))

run("truncate auth.users cascade")
def user(email, name):
    return value(f"insert into auth.users(email, raw_user_meta_data) values ('{email}','{{\"name\":\"{name}\"}}') returning id")
A, B, C, E = user('a@t', '김코치'), user('b@t', '이선수'), user('c@t', '박회원'), user('e@t', '정회원')
value(f"update profiles set coach_enabled=true where id='{A}'")

# ───────── ① 초대 코드 ─────────
PL = value("insert into coach_plans(title, price, period_days, refund_policy) values ('1개월', 99000, 30, '시작 7일 이내 전액 환불') returning id", uid=A)
eq("요금제에 환불 규정 저장", value(f"select refund_policy from coach_plans where id='{PL}'", uid=B), "시작 7일 이내 전액 환불")
CODE = value(f"select create_invite('{PL}')", uid=A)
eq("코치: 초대 코드 생성 (6자리)", len(CODE), 6)
fail_("남의 요금제로 초대 불가", f"select create_invite('{PL}')", uid=C, contains="내 요금제")
fail_("내가 만든 코드는 내가 못 씀", f"select accept_invite('{CODE}')", uid=A, contains="내가 만든")
LB = value(f"select accept_invite('{CODE.lower()}')", uid=B)
eq("애슬릿: 코드 입력(소문자도 OK) → 바로 코칭 중", value(f"select status||'/'||price from coaching_links where id='{LB}'", uid=B), "active/99000")
eq("코치에게 '초대를 수락했어요' 알림", value(f"select title from notifications where user_id='{A}' order by created_at desc limit 1", uid=A), "초대를 수락했어요")
fail_("이미 사용된 코드", f"select accept_invite('{CODE}')", uid=C, contains="이미 사용")
fail_("없는 코드", "select accept_invite('ZZZZZZ')", uid=C, contains="찾을 수 없")
CODE2 = value("select create_invite()", uid=A)
run(f"update coach_invites set expires_at = now() - interval '1 minute' where code='{CODE2}'")
fail_("기간 지난 코드", f"select accept_invite('{CODE2}')", uid=C, contains="기간이 지난")
eq("다른 사람은 초대 목록 못 봄", value("select count(*) from coach_invites", uid=C), "0")
fail_("초대 코드 직접 만들기 불가", f"insert into coach_invites(code, coach_id) values ('AAAAAA','{A}')", uid=A)

# ───────── 프로그램 + 기록 준비 ─────────
P = value(f"insert into programs(athlete_id, title) values ('{B}','4주 블록') returning id", uid=A)
D1 = value(f"insert into program_days(program_id, week, day) values ('{P}',1,1) returning id", uid=A)
D2 = value(f"insert into program_days(program_id, week, day) values ('{P}',1,3) returning id", uid=A)
X1 = value(f"insert into program_exercises(day_id, name, sets) values ('{D1}','백스쿼트',5) returning id", uid=A)
X2 = value(f"insert into program_exercises(day_id, name, sets) values ('{D1}','레그컬',3) returning id", uid=A)
X3 = value(f"insert into program_exercises(day_id, name, sets) values ('{D2}','벤치',5) returning id", uid=A)
value(f"insert into workout_logs(exercise_id, set_no, done, actual_weight) values ('{X1}',1,true,100) returning id", uid=B)
V = value(f"insert into workout_videos(program_id, exercise_id, storage_path, set_no) values ('{P}','{X1}','{B}/v1.mp4',1) returning id", uid=B)
FB = value(f"insert into workout_videos(program_id, exercise_id, kind, parent_id, note) values ('{P}','{X1}','feedback','{V}','무릎 확인') returning id", uid=A)

# ───────── ④ 삭제 잠금 ─────────
fail_("기록 있는 종목 삭제 불가", f"delete from program_exercises where id='{X1}'", uid=A, contains="기록이 있는 종목")
ok_("기록 없는 종목은 삭제 가능", f"delete from program_exercises where id='{X2}' returning id", uid=A, contains=X2)
fail_("기록 있는 날 삭제 불가", f"delete from program_days where id='{D1}'", uid=A, contains="기록이 있는 날")
ok_("기록 없는 날은 삭제 가능", f"delete from program_days where id='{D2}' returning id", uid=A, contains=D2)
fail_("기록 있는 프로그램 삭제 불가 (숨기기 안내)", f"delete from programs where id='{P}'", uid=A, contains="숨기기")
ok_("기록 있는 종목도 내용 수정은 가능", f"update program_exercises set name='백스쿼트(하이바)' where id='{X1}' returning name", uid=A, contains="하이바")
eq("기록 있는 종목 목록 (코치)", value(f"select string_agg(x::text, ',') from recorded_exercise_ids('{P}') x", uid=A), X1)
eq("기록 있는 종목 목록 (애슬릿)", value(f"select count(*) from recorded_exercise_ids('{P}')", uid=B), "1")
eq("관계없는 사람은 목록 못 봄", value(f"select count(*) from recorded_exercise_ids('{P}')", uid=C), "0")

# ───────── ④ 프로그램 수정 알림 (30분에 한 번) ─────────
eq("만들자마자 수정하면 '새 프로그램' 알림만",
   value(f"update programs set title='4주 블록' where id='{P}'; select count(*) from notifications where user_id='{B}' and kind='program_updated'", uid=A), "0")
run(f"update notifications set created_at = now() - interval '1 hour' where link_id='{P}'")
value(f"update programs set title='4주 블록 v2' where id='{P}' returning id", uid=A)
value(f"update programs set title='4주 블록 v3' where id='{P}' returning id", uid=A)
eq("30분 지나 수정 → 알림 1번 (연속 수정은 1번만)",
   value(f"select count(*) from notifications where user_id='{B}' and kind='program_updated'", uid=B), "1")

# ───────── ⑨ 영상 보존 ─────────
eq("코치가 애슬릿 영상 메모 변경 불가",
   value(f"update workout_videos set note='코치가 바꿈', coach_id='{C}' where id='{V}'; select coalesce(note,'(없음)')||'/'||(coach_id='{A}') from workout_videos where id='{V}'", uid=A),
   "(없음)/true")
fail_("남의 영상 삭제 불가", f"select delete_my_video('{V}')", uid=A, contains="내가 올린")
eq("애슬릿: 영상 삭제 → 파일 경로 반환", value(f"select delete_my_video('{V}')", uid=B), f"{B}/v1.mp4")
eq("영상은 '삭제됨'으로 남음", value(f"select (storage_path is null)::text||'/'||(deleted_at is not null) from workout_videos where id='{V}'", uid=B), "true/true")
eq("코치 피드백은 그대로", value(f"select note from workout_videos where id='{FB}'", uid=B), "무릎 확인")
ok_("코치: 내 피드백은 완전 삭제", f"select delete_my_video('{FB}')", uid=A)
eq("피드백 삭제됨", value(f"select count(*) from workout_videos where id='{FB}'", uid=A), "0")

# ───────── ⑤ 종료 사유 ─────────
fail_("코치가 종료할 때 사유 없으면 거부", f"update coaching_links set status='ended' where id='{LB}'", uid=A, contains="종료 사유")
ok_("사유와 함께 종료", f"update coaching_links set status='ended', end_reason='개인 사정으로 코칭 중단' where id='{LB}' returning status", uid=A, contains="ended")
eq("애슬릿 알림에 사유 포함",
   value(f"select body from notifications where user_id='{B}' and kind='ended'", uid=B),
   "김코치 코치가 코칭을 종료했어요. 사유: 개인 사정으로 코칭 중단 받은 프로그램과 내 기록은 계속 볼 수 있어요.")
eq("종료 시각·종료한 사람 기록", value(f"select (ended_at is not null)::text||'/'||(ended_by='{A}') from coaching_links where id='{LB}'", uid=B), "true/true")

# ───────── ⑥ 종료 후 권한 ─────────
eq("종료 후 코치는 프로그램 수정 불가",
   value(f"with u as (update programs set title='x' where id='{P}' returning 1) select count(*) from u", uid=A), "0")
fail_("종료 후 코치는 종목 추가 불가", f"insert into program_exercises(day_id, name) values ('{D1}','x')", uid=A)
fail_("종료 후 코치는 피드백 불가", f"insert into workout_videos(program_id, kind, parent_id, note) values ('{P}','feedback','{V}','x')", uid=A)
eq("종료 후 30일 이내: 코치가 기록 열람 가능", value(f"select count(*) from workout_logs where exercise_id='{X1}'", uid=A), "1")
eq("애슬릿은 계속 프로그램·기록 열람", value(f"select (select count(*) from programs)||'/'||(select count(*) from workout_logs)", uid=B), "1/1")
run(f"update coaching_links set ended_at = now() - interval '31 days' where id='{LB}'")
eq("30일 지나면 코치는 기록 못 봄", value(f"select count(*) from workout_logs", uid=A), "0")
eq("30일 지나면 코치는 영상 못 봄", value(f"select count(*) from workout_videos where kind='workout'", uid=A), "0")
eq("코치가 쓴 프로그램 내용은 계속 보임", value(f"select count(*) from programs where id='{P}'", uid=A), "1")
eq("애슬릿 기록은 그대로 유지", value(f"select count(*) from workout_logs", uid=B), "1")
LB2 = value(f"select accept_invite('{value('select create_invite()', uid=A)}')", uid=B)
eq("새 초대로 다시 시작하면 같은 관계가 코칭 중으로", (LB2 == LB, value(f"select status||'/'||coalesce(end_reason,'-') from coaching_links where id='{LB}'", uid=B)), (True, "active/-"))
eq("다시 코칭 중이면 기록 열람 가능", value(f"select count(*) from workout_logs", uid=A), "1")

# ───────── ⑦ 차단 · 재신청 대기 · 문의 설정 ─────────
RE = value(f"select get_or_create_room('{A}')", uid=E)
ok_("차단 전: 문의 메시지", f"insert into messages(room_id, body) values ('{RE}','문의드려요') returning id", uid=E)
LE = value(f"insert into coaching_links(coach_id, athlete_id) values ('{A}','{E}') returning id", uid=E)
ok_("코치: 거절", f"update coaching_links set status='rejected' where id='{LE}' returning status", uid=A, contains="rejected")
fail_("거절 직후 재신청 불가 (7일 대기)", f"update coaching_links set status='pending' where id='{LE}'", uid=E, contains="7일 뒤")
ok_("코치: 차단", f"insert into coach_blocks(athlete_id) values ('{E}') returning athlete_id", uid=A, contains=E)
run(f"update coaching_links set rejected_at = now() - interval '8 days' where id='{LE}'")
fail_("차단되면 7일 지나도 재신청 불가", f"update coaching_links set status='pending' where id='{LE}'", uid=E, contains="신청할 수 없")
fail_("차단되면 메시지 불가", f"insert into messages(room_id, body) values ('{RE}','또 문의')", uid=E)
fail_("차단되면 코치도 그 방에 메시지 불가", f"insert into messages(room_id, body) values ('{RE}','x')", uid=A)
fail_("차단되면 초대 코드도 불가", f"select accept_invite('{value('select create_invite()', uid=A)}')", uid=E, contains="신청할 수 없")
eq("애슬릿은 차단 목록 못 봄", value("select count(*) from coach_blocks", uid=E), "0")
ok_("코치: 차단 해제", f"delete from coach_blocks where athlete_id='{E}' returning athlete_id", uid=A, contains=E)
ok_("해제 후 메시지 가능", f"insert into messages(room_id, body) values ('{RE}','감사합니다') returning id", uid=E)
value(f"update profiles set accept_inquiries=false where id='{A}'", uid=A)
fail_("문의 받기 끄면 관계없는 사람은 새 대화 불가", f"select get_or_create_room('{A}')", uid=C, contains="메시지를 보낼 수")
eq("문의 받기 꺼도 코칭 관계(신청 포함)는 대화 가능", len(value(f"select get_or_create_room('{A}')", uid=B)), 36)

# ───────── ⑧ 코칭 인원 공개 ─────────
eq("기본: 코칭 인원 공개", value(f"select active_count from coach_stats() where coach_id='{A}'", uid=C), "1")
value(f"update profiles set show_athlete_count=false where id='{A}'", uid=A)
eq("비공개하면 다른 사람에겐 안 보임", value(f"select coalesce(active_count::text,'비공개') from coach_stats() where coach_id='{A}'", uid=C), "비공개")
eq("본인에게는 보임", value(f"select active_count from coach_stats() where coach_id='{A}'", uid=A), "1")

passed = sum(1 for r in results if r[0])
for ok, name, detail in results:
    print(("✅" if ok else "❌"), name, ("" if ok else f"\n     → {str(detail)[:300]}"))
print(f"\n{passed}/{len(results)} 통과")
sys.exit(0 if passed == len(results) else 1)
