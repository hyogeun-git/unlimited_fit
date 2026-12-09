"""v7: 삭제 기능 시나리오 테스트 (메시지 삭제 · 대화방 숨기기 · 알림 삭제 · 초대 취소 · 회원 탈퇴)"""
import subprocess, sys
PSQL = ["psql", "-h", "/tmp/pg", "-p", "5433", "-U", "postgres", "-d", "uf", "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1"]
results = []
def run(sql, uid=None):
    body = (f"begin; set local role authenticated; set local request.jwt.claim.sub = '{uid}'; {sql}; commit;" if uid else sql)
    p = subprocess.run(PSQL + ["-c", body], capture_output=True, text=True)
    return p.returncode == 0, (p.stdout + p.stderr).strip()
def value(sql, uid=None):
    ok, out = run(sql, uid)
    if not ok: raise RuntimeError(out)
    lines = [l for l in out.splitlines() if l and not l.startswith(("BEGIN", "SET", "COMMIT"))]
    return lines[-1] if lines else ""
def ok_(name, sql, uid=None, contains=None):
    ok, out = run(sql, uid); passed = ok and (contains is None or contains in out)
    results.append((passed, name, "" if passed else out))
def fail_(name, sql, uid=None, contains=None):
    ok, out = run(sql, uid); passed = (not ok) and (contains is None or contains in out)
    results.append((passed, name, "" if passed else out))
def eq(name, got, want): results.append((got == want, name, f"got={got!r} want={want!r}"))

run("truncate auth.users cascade")
def user(email, name): return value(f"insert into auth.users(email, raw_user_meta_data) values ('{email}','{{\"name\":\"{name}\"}}') returning id")
A, B, C = user('a@t', '김코치'), user('b@t', '이선수'), user('c@t', '박회원')
value(f"update profiles set coach_enabled=true where id='{A}'")
LB = value(f"select accept_invite('{value('select create_invite()', uid=A)}')", uid=B)

# ───────── 메시지 삭제 ─────────
R = value(f"select get_or_create_room('{A}')", uid=B)
M1 = value(f"insert into messages(room_id, body) values ('{R}','첫 메시지') returning id", uid=B)
M2 = value(f"insert into messages(room_id, body) values ('{R}','잘못 보낸 메시지') returning id", uid=B)
eq("마지막 메시지 = 잘못 보낸 메시지", value(f"select last_message from my_chat_rooms() where room_id='{R}'", uid=A), "잘못 보낸 메시지")
eq("남의 메시지는 삭제 불가", value(f"with d as (delete from messages where id='{M2}' returning 1) select count(*) from d", uid=A), "0")
ok_("내 메시지 삭제", f"delete from messages where id='{M2}' returning id", uid=B, contains=M2)
eq("삭제 후 마지막 메시지 다시 계산", value(f"select last_message from my_chat_rooms() where room_id='{R}'", uid=A), "첫 메시지")
ok_("마지막 남은 메시지도 삭제", f"delete from messages where id='{M1}' returning id", uid=B, contains=M1)
eq("메시지가 없으면 마지막 메시지 비움", value(f"select coalesce(last_message,'(없음)') from my_chat_rooms() where room_id='{R}'", uid=A), "(없음)")

# ───────── 대화방 숨기기 ─────────
value(f"insert into messages(room_id, body) values ('{R}','안녕하세요') returning id", uid=B)
ok_("코치: 대화방 숨기기", f"select hide_room('{R}')", uid=A)
eq("숨긴 방은 목록에서 빠짐", value("select count(*) from my_chat_rooms()", uid=A), "0")
eq("상대 목록에는 그대로", value("select count(*) from my_chat_rooms()", uid=B), "1")
eq("숨긴 방은 안 읽음 배지에서도 빠짐", value("select unread_messages from my_badges()", uid=A), "0")
run("select pg_sleep(0.01)")
value(f"insert into messages(room_id, body) values ('{R}','새 메시지') returning id", uid=B)
eq("새 메시지가 오면 다시 보임 (안 읽음 1)", value(f"select unread from my_chat_rooms() where room_id='{R}'", uid=A), "1")
fail_("남의 방은 숨기기 불가", f"select hide_room('{R}')", uid=C)

# ───────── 알림 삭제 / 초대 취소 ─────────
n = value(f"select count(*) from notifications where user_id='{A}'", uid=A)
eq("코치에게 알림이 있음", int(n) > 0, True)
ok_("내 알림 모두 지우기", f"with d as (delete from notifications where user_id='{A}' returning 1) select count(*) from d", uid=A, contains=n)
eq("남의 알림은 삭제 불가", value(f"with d as (delete from notifications where user_id='{B}' returning 1) select count(*) from d", uid=A), "0")
CODE = value("select create_invite()", uid=A)
eq("보낸 초대 코드 목록 (사용 전 1개)", value("select count(*) from coach_invites where used_by is null", uid=A), "1")
ok_("초대 코드 취소", f"delete from coach_invites where code='{CODE}' returning code", uid=A, contains=CODE)
fail_("취소한 코드는 못 씀", f"select accept_invite('{CODE}')", uid=C, contains="찾을 수 없")

# ───────── 베타 의견 (v8) ─────────
ok_("의견 보내기", "insert into beta_feedback(kind, mode, message, app_version, platform) values ('bug','athlete','영상 업로드가 느려요','0.1.0-beta','android') returning kind", uid=B, contains="bug")
eq("내 의견만 보임", value("select count(*) from beta_feedback", uid=B), "1")
eq("남의 의견은 못 봄", value("select count(*) from beta_feedback", uid=C), "0")
fail_("남의 이름으로 의견 불가", f"insert into beta_feedback(user_id, message) values ('{B}','x')", uid=C)
fail_("빈 의견 거부", "insert into beta_feedback(message) values ('  ')", uid=C)
fail_("이상한 종류 거부", "insert into beta_feedback(kind, message) values ('hack','x')", uid=C)

# ───────── 회원 탈퇴 ─────────
P = value(f"insert into programs(athlete_id, title) values ('{B}','4주 블록') returning id", uid=A)
D = value(f"insert into program_days(program_id, week, day) values ('{P}',1,1) returning id", uid=A)
X = value(f"insert into program_exercises(day_id, name, sets) values ('{D}','스쿼트',5) returning id", uid=A)
value(f"insert into workout_logs(exercise_id, set_no, done) values ('{X}',1,true) returning id", uid=B)
V = value(f"insert into workout_videos(program_id, exercise_id, storage_path) values ('{P}','{X}','{B}/a.mp4') returning id", uid=B)
value(f"insert into workout_videos(program_id, exercise_id, kind, parent_id, note) values ('{P}','{X}','feedback','{V}','좋아요') returning id", uid=A)
fail_("코칭 중이면 코치 탈퇴 불가", "select delete_my_account()", uid=A, contains="코칭을 먼저 종료")
ok_("코칭 종료", f"update coaching_links set status='ended', end_reason='탈퇴 예정' where id='{LB}' returning status", uid=A, contains="ended")
ok_("코치: 회원 탈퇴", "select delete_my_account()", uid=A)
eq("코치 계정 삭제됨", value(f"select count(*) from auth.users where id='{A}'"), "0")
eq("애슬릿 프로그램은 남음 (코치 칸만 비움)", value(f"select title||'/'||coalesce(coach_id::text,'없음') from programs where id='{P}'", uid=B), "4주 블록/없음")
eq("애슬릿 기록·운동 영상도 남음", value(f"select (select count(*) from workout_logs)||'/'||(select count(*) from workout_videos where kind='workout')", uid=B), "1/1")
eq("탈퇴한 코치의 피드백은 삭제", value("select count(*) from workout_videos where kind='feedback'", uid=B), "0")
eq("탈퇴로 '프로그램 수정' 알림이 가지 않음", value(f"select count(*) from notifications where user_id='{B}' and kind='program_updated'", uid=B), "0")
ok_("애슬릿: 회원 탈퇴", "select delete_my_account()", uid=B)
eq("탈퇴해도 베타 의견은 남음 (작성자만 비움)", value("select count(*)||'/'||count(user_id) from beta_feedback"), "1/0")
eq("애슬릿 데이터 모두 삭제", value("select (select count(*) from programs)+(select count(*) from workout_logs)+(select count(*) from workout_videos)+(select count(*) from chat_rooms)"), "0")
fail_("로그인 안 하면 탈퇴 불가", "set local role authenticated; select delete_my_account()")

passed = sum(1 for r in results if r[0])
for ok, name, detail in results: print(("✅" if ok else "❌"), name, ("" if ok else f"\n     → {str(detail)[:300]}"))
print(f"\n{passed}/{len(results)} 통과"); sys.exit(0 if passed == len(results) else 1)
