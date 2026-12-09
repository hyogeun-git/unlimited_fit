"""언리미티드 핏 DB 시나리오 테스트 (가짜 Supabase 환경)
앱이 실제로 보내는 쿼리와 같은 형태로, 사용자별 권한(RLS)을 확인한다.
"""
import subprocess
import sys

PSQL = ["psql", "-h", "/tmp/pg", "-p", "5433", "-U", "postgres", "-d", "uf",
        "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1"]

results = []


def run(sql, uid=None):
    """uid가 있으면 그 사용자로 로그인한 상태(authenticated)로 실행"""
    if uid:
        body = (f"begin; set local role authenticated; "
                f"set local request.jwt.claim.sub = '{uid}'; {sql}; commit;")
    else:
        body = sql
    p = subprocess.run(PSQL + ["-c", body], capture_output=True, text=True)
    return p.returncode == 0, (p.stdout + p.stderr).strip()


def expect_ok(name, sql, uid=None, contains=None):
    ok, out = run(sql, uid)
    passed = ok and (contains is None or contains in out)
    results.append((passed, name, out if not passed else ""))
    return out


def expect_fail(name, sql, uid=None):
    ok, out = run(sql, uid)
    results.append((not ok, name, out if ok else ""))


def value(sql, uid=None):
    ok, out = run(sql, uid)
    if not ok:
        raise RuntimeError(out)
    lines = [l for l in out.splitlines() if l and not l.startswith(("BEGIN", "SET", "COMMIT"))]
    return lines[-1] if lines else ""


# ───────── 0. 초기화 ─────────
run("truncate auth.users cascade")

# ───────── 1. 회원가입 트리거 ─────────
A = value("insert into auth.users(email, raw_user_meta_data) values "
          "('coach@test.com', '{\"name\":\"김코치\"}') returning id")
B = value("insert into auth.users(email, raw_user_meta_data) values "
          "('athlete@test.com', '{\"name\":\"이선수\"}') returning id")
C = value("insert into auth.users(email) values ('other@test.com') returning id")

expect_ok("가입 시 프로필 자동 생성 (이름 포함)",
          f"select name from profiles where id='{A}'", contains="김코치")
expect_ok("코드 인증 가입(이름 없음) → 이메일 앞부분으로 이름 생성",
          f"select name from profiles where id='{C}'", contains="other")
expect_ok("새 프로필 기본값: 애슬릿 모드, 코치 비활성",
          f"select last_mode||','||coach_enabled from profiles where id='{B}'",
          contains="athlete,false")

# ───────── 2. 프로필 / 설정 ─────────
expect_ok("코치: 설정에서 코치 활동 켜기 + 소개",
          "update profiles set coach_enabled=true, coach_bio='파워리프팅' "
          f"where id='{A}' returning id", uid=A, contains=A)
out = value(f"with u as (update profiles set name='해킹' where id='{B}' returning 1) "
            "select count(*) from u", uid=A)
results.append((out == "0", "남의 프로필은 수정 불가", out))
expect_ok("애슬릿: 코치 목록 조회 (coach_enabled=true, 나 제외)",
          f"select string_agg(name, ',') from profiles where coach_enabled and id <> '{B}'",
          uid=B, contains="김코치")
out = value("select count(*) from profiles where coach_enabled", uid=B)
results.append((out == "1", "코치 활동 안 켠 사람은 목록에 없음", out))
expect_ok("모드 저장 (last_mode=coach)",
          f"update profiles set last_mode='coach' where id='{A}' returning id",
          uid=A, contains=A)
expect_fail("잘못된 모드 값은 거부",
            f"update profiles set last_mode='admin' where id='{A}'", uid=A)

# ───────── 3. 코칭 신청 / 수락 ─────────
expect_fail("애슬릿이 처음부터 active로 신청 불가",
            f"insert into coaching_links(coach_id, athlete_id, status) values ('{A}','{B}','active')", uid=B)
expect_fail("다른 사람 명의로 신청 불가",
            f"insert into coaching_links(coach_id, athlete_id, message) values ('{A}','{C}','x')", uid=B)
expect_fail("자기 자신에게 신청 불가",
            f"insert into coaching_links(coach_id, athlete_id) values ('{B}','{B}')", uid=B)
L = expect_ok("애슬릿 → 코치 코칭 신청",
              f"insert into coaching_links(coach_id, athlete_id, message) values ('{A}','{B}','잘 부탁드려요') returning id",
              uid=B)
L = [l for l in L.splitlines() if len(l) == 36][0]
expect_fail("중복 신청은 거부(unique)",
            f"insert into coaching_links(coach_id, athlete_id) values ('{A}','{B}')", uid=B)
out = value("select count(*) from coaching_links", uid=C)
results.append((out == "0", "제3자는 비공개 신청을 볼 수 없음", out))
out = value(f"select count(*) from coaching_links where coach_id='{A}' and status in ('pending','active')", uid=A)
results.append((out == "1", "코치는 받은 신청을 볼 수 있음", out))
expect_fail("애슬릿이 스스로 수락(active) 불가",
            f"update coaching_links set status='active' where id='{L}'", uid=B)
expect_ok("코치가 거절",
          f"update coaching_links set status='rejected' where id='{L}' returning status",
          uid=A, contains="rejected")
expect_fail("거절 직후 재신청은 7일 대기",
            f"update coaching_links set status='pending' where id='{L}'", uid=B)
run(f"update coaching_links set rejected_at = now() - interval '8 days' where id='{L}'")  # 8일 지난 것처럼
expect_ok("7일 지나면 재신청 가능",
          f"update coaching_links set status='pending', message='다시 신청' where id='{L}' returning status",
          uid=B, contains="pending")
expect_ok("코치가 수락",
          f"update coaching_links set status='active' where id='{L}' returning status",
          uid=A, contains="active")
out = value(f"with u as (update coaching_links set status='active' where id='{L}' returning 1) select count(*) from u", uid=C)
results.append((out == "0", "제3자는 관계를 바꿀 수 없음", out))

# ───────── 4. 프로그램 작성 ─────────
expect_fail("수락 안 된 애슬릿에게는 프로그램 생성 불가",
            f"insert into programs(athlete_id, title) values ('{C}','x')", uid=A)
expect_fail("애슬릿은 프로그램 생성 불가",
            f"insert into programs(athlete_id, title) values ('{B}','x')", uid=B)
P = value(f"insert into programs(athlete_id, title, start_date) values ('{B}','4주 스트렝스', current_date) returning id", uid=A)
results.append((len(P) == 36, "코치가 프로그램 생성 (coach_id 자동 = 본인)", P))
expect_ok("운동 요일 기본값 = 매일(주 7일)",
          f"select training_days::text from programs where id='{P}'", contains="{1,2,3,4,5,6,7}")
expect_ok("운동 요일 변경: 월·수·금 (주 3일)",
          f"update programs set training_days='{{1,3,5}}' where id='{P}' returning cardinality(training_days)",
          uid=A, contains="3")
expect_fail("운동 요일 0개는 거부",
            f"update programs set training_days='{{}}' where id='{P}'", uid=A)
expect_fail("없는 요일(8) 거부",
            f"update programs set training_days='{{1,8}}' where id='{P}'", uid=A)
out = value(f"with u as (update programs set training_days='{{1}}' where id='{P}' returning 1) select count(*) from u", uid=B)
results.append((out == "0", "애슬릿은 운동 요일 변경 불가", out))
expect_ok("생성된 프로그램의 coach_id가 코치 본인",
          f"select coach_id from programs where id='{P}'", contains=A)
D = value(f"insert into program_days(program_id, week, day, title) values ('{P}',1,1,'하체') returning id", uid=A)
results.append((len(D) == 36, "코치가 일차 추가", D))
E = value("insert into program_exercises(day_id, sort, name, sets, reps, weight_kg, percent_1rm, rpe, rest_sec, memo) "
          f"values ('{D}',0,'백스쿼트',5,'5',100,75,8,180,'무릎 바깥') returning id", uid=A)
results.append((len(E) == 36, "코치가 종목 추가 (%1RM·RPE·휴식 포함)", E))
expect_fail("같은 주차·일차 중복 생성 불가",
            f"insert into program_days(program_id, week, day) values ('{P}',1,1)", uid=A)
expect_fail("일차 범위(1~7) 밖은 거부",
            f"insert into program_days(program_id, week, day) values ('{P}',1,8)", uid=A)
expect_fail("애슬릿은 일차 추가 불가",
            f"insert into program_days(program_id, week, day) values ('{P}',1,2)", uid=B)
expect_fail("애슬릿은 종목 추가 불가",
            f"insert into program_exercises(day_id, name) values ('{D}','x')", uid=B)
out = value(f"with u as (update program_exercises set weight_kg=999 where id='{E}' returning 1) select count(*) from u", uid=B)
results.append((out == "0", "애슬릿은 종목 수정 불가", out))
expect_ok("코치는 종목 수정 가능",
          f"update program_exercises set weight_kg=102.5 where id='{E}' returning weight_kg",
          uid=A, contains="102.5")
expect_ok("코치: 프로그램 제목·메모 수정",
          f"update programs set title='4주 블록', notes='1RM 140' where id='{P}' returning title",
          uid=A, contains="4주 블록")

# 애슬릿이 받는 화면 (프로그램 → 일차 → 종목)
expect_ok("애슬릿: 받은 프로그램 조회",
          f"select title from programs where athlete_id='{B}'", uid=B, contains="4주 블록")
expect_ok("애슬릿: 일차·종목 조회",
          f"select e.name from program_days d join program_exercises e on e.day_id=d.id where d.program_id='{P}'",
          uid=B, contains="백스쿼트")
out = value(f"select count(*) from programs", uid=C)
results.append((out == "0", "제3자는 남의 프로그램을 볼 수 없음", out))
out = value(f"select count(*) from program_exercises", uid=C)
results.append((out == "0", "제3자는 남의 종목을 볼 수 없음", out))

# ───────── 5. 운동 기록 (세트 체크) ─────────
UPSERT = ("insert into workout_logs(exercise_id, athlete_id, set_no, done, updated_at) "
          "values ('{e}','{u}',{s},{d},now()) on conflict (exercise_id, set_no) "
          "do update set done=excluded.done, updated_at=excluded.updated_at returning done")
expect_ok("애슬릿: 1세트 완료 체크", UPSERT.format(e=E, u=B, s=1, d="true"), uid=B, contains="t")
expect_ok("애슬릿: 2세트 완료 체크", UPSERT.format(e=E, u=B, s=2, d="true"), uid=B, contains="t")
expect_ok("애슬릿: 1세트 체크 해제(같은 행 업데이트)", UPSERT.format(e=E, u=B, s=1, d="false"), uid=B, contains="f")
out = value(f"select count(*) from workout_logs where exercise_id='{E}' and done", uid=B)
results.append((out == "1", "완료 세트 수 계산 (2세트만 완료)", out))
out = value(f"select count(*) from workout_logs where exercise_id='{E}'", uid=A)
results.append((out == "2", "코치는 애슬릿 기록을 볼 수 있음", out))
out = value(f"select count(*) from workout_logs", uid=C)
results.append((out == "0", "제3자는 기록을 볼 수 없음", out))
expect_fail("제3자는 남의 프로그램에 기록 불가",
            UPSERT.format(e=E, u=C, s=3, d="true"), uid=C)
expect_fail("코치가 애슬릿 대신 기록 체크 불가",
            UPSERT.format(e=E, u=A, s=3, d="true"), uid=A)


# ───────── 5-2. 실제 기록 (무게·횟수·RPE·메모, 추가 세트) ─────────
LOG = ("insert into workout_logs(exercise_id, athlete_id, set_no, done, actual_weight, actual_reps, actual_rpe, note, updated_at) "
       "values ('{e}','{u}',{s},{d},{w},{r},{rpe},{note},now()) on conflict (exercise_id, set_no) "
       "do update set done=excluded.done, actual_weight=excluded.actual_weight, actual_reps=excluded.actual_reps, "
       "actual_rpe=excluded.actual_rpe, note=excluded.note, updated_at=excluded.updated_at returning actual_weight")
expect_ok("애슬릿: 실제 무게·횟수·RPE·메모 기록 (계획과 다르게)",
          LOG.format(e=E, u=B, s=2, d="true", w=97.5, r=4, rpe=9, note="'허리 살짝 불편'"), uid=B, contains="97.5")
expect_ok("애슬릿: 계획(5세트)보다 많은 6세트 추가 기록",
          LOG.format(e=E, u=B, s=6, d="true", w=90, r=8, rpe="null", note="null"), uid=B, contains="90")
expect_ok("코치: 실제 기록 확인 (무게·RPE·메모)",
          f"select actual_weight||'/'||actual_rpe||'/'||note from workout_logs where exercise_id='{E}' and set_no=2",
          uid=A, contains="97.5/9/허리 살짝 불편")
expect_ok("애슬릿: 추가 세트 삭제",
          f"delete from workout_logs where exercise_id='{E}' and set_no=6 returning set_no", uid=B, contains="6")

# ───────── 5-3. 종목 메모 / 그날 메모 ─────────
NOTE = ("insert into exercise_notes(exercise_id, athlete_id, actual_name, note) values ('{e}','{u}',{n},{m}) "
        "on conflict (exercise_id) do update set actual_name=excluded.actual_name, note=excluded.note returning exercise_id")
expect_ok("애슬릿: 종목 변경(프론트 스쿼트로) + 메모",
          NOTE.format(e=E, u=B, n="'프론트 스쿼트'", m="'바벨 랙 부족'"), uid=B, contains=E)
expect_ok("애슬릿: 종목 메모 수정",
          NOTE.format(e=E, u=B, n="null", m="'수정한 메모'"), uid=B, contains=E)
expect_ok("코치: 애슬릿 종목 메모 확인",
          f"select note from exercise_notes where exercise_id='{E}'", uid=A, contains="수정한 메모")
expect_fail("코치는 애슬릿 종목 메모 작성 불가",
            NOTE.format(e=E, u=A, n="null", m="'x'"), uid=A)
out = value("select count(*) from exercise_notes", uid=C)
results.append((out == "0", "제3자는 종목 메모를 볼 수 없음", out))
DN = ("insert into day_notes(day_id, athlete_id, note, session_rpe) values ('{d}','{u}',{m},{r}) "
      "on conflict (day_id) do update set note=excluded.note, session_rpe=excluded.session_rpe returning session_rpe")
expect_ok("애슬릿: 그날 운동 메모 + 전체 강도",
          DN.format(d=D, u=B, m="'컨디션 좋음'", r=8), uid=B, contains="8")
expect_ok("코치: 그날 메모 확인",
          f"select note from day_notes where day_id='{D}'", uid=A, contains="컨디션 좋음")
expect_fail("제3자는 그날 메모 작성 불가", DN.format(d=D, u=C, m="'x'", r=1), uid=C)

# ───────── 5-4. 영상 (운동 영상 / 피드백) ─────────
VP = f"{B}/squat1.mp4"
V = value(f"insert into workout_videos(program_id, exercise_id, storage_path, note) values ('{P}','{E}','{VP}','2세트 영상') returning id", uid=B)
results.append((len(V) == 36, "애슬릿: 운동 영상 등록", V))
expect_ok("영상의 애슬릿·코치가 프로그램에서 자동 지정",
          f"select (athlete_id='{B}')::text||(coach_id='{A}')::text from workout_videos where id='{V}'", contains="truetrue")
V2 = value(f"insert into workout_videos(program_id, exercise_id, storage_path, athlete_id, coach_id) values ('{P}','{E}','{B}/x.mp4','{C}','{C}') returning coach_id", uid=B)
results.append((V2 == A, "애슬릿·코치를 속여 넣어도 프로그램 기준으로 덮어씀", V2))
expect_fail("애슬릿은 피드백 종류로 등록 불가",
            f"insert into workout_videos(program_id, kind, parent_id, note) values ('{P}','feedback','{V}','x')", uid=B)
expect_fail("코치는 운동 영상 종류로 등록 불가",
            f"insert into workout_videos(program_id, kind, storage_path) values ('{P}','workout','{A}/x.mp4')", uid=A)
expect_fail("제3자는 남의 프로그램에 영상 등록 불가",
            f"insert into workout_videos(program_id, storage_path) values ('{P}','{C}/x.mp4')", uid=C)
expect_fail("영상도 글도 없는 등록은 거부",
            f"insert into workout_videos(program_id) values ('{P}')", uid=B)
FB = value(f"insert into workout_videos(program_id, exercise_id, kind, parent_id, note, storage_path) values ('{P}','{E}','feedback','{V}','무릎이 안으로 모여요','{A}/fb1.mp4') returning id", uid=A)
results.append((len(FB) == 36, "코치: 피드백(글+영상) 등록", FB))
expect_ok("코치: 텍스트만 있는 피드백 등록",
          f"insert into workout_videos(program_id, kind, parent_id, note) values ('{P}','feedback','{V}','좋아요!') returning kind",
          uid=A, contains="feedback")
expect_fail("원본 영상 없는 피드백은 거부",
            f"insert into workout_videos(program_id, kind, note) values ('{P}','feedback','x')", uid=A)
expect_ok("애슬릿: 내 영상에 달린 피드백 확인",
          f"select count(*) from workout_videos where parent_id='{V}'", uid=B, contains="2")
expect_ok("코치: 받은 운동 영상 목록",
          f"select count(*) from workout_videos where coach_id='{A}' and kind='workout'", uid=A, contains="2")
out = value("select count(*) from workout_videos", uid=C)
results.append((out == "0", "제3자는 영상 목록을 볼 수 없음", out))
expect_ok("코치: 영상 확인 표시(coach_seen_at)",
          f"update workout_videos set coach_seen_at=now() where id='{V}' returning id", uid=A, contains=V)
out = value(f"with d as (delete from workout_videos where id='{FB}' returning 1) select count(*) from d", uid=B)
results.append((out == "0", "애슬릿은 코치 피드백 삭제 불가", out))

# ───────── 5-4b. 영상 맥락(세트 번호) / 피드백 확인 표시 ─────────
expect_ok("애슬릿: 몇 세트 영상인지 지정해서 등록",
          f"insert into workout_videos(program_id, exercise_id, storage_path, set_no, note) values ('{P}','{E}','{B}/set3.mp4',3,'3세트') returning set_no",
          uid=B, contains="3")
expect_fail("잘못된 세트 번호(0)는 거부",
            f"insert into workout_videos(program_id, exercise_id, storage_path, set_no) values ('{P}','{E}','{B}/x0.mp4',0)", uid=B)
expect_ok("영상 → 종목 → 주차·요일 연결 조회 (맥락 표시용)",
          f"select e.name||'/W'||d.week||'/'||d.day from workout_videos v join program_exercises e on e.id=v.exercise_id "
          f"join program_days d on d.id=e.day_id where v.id='{V}'", uid=B, contains="백스쿼트/W1/1")
expect_ok("애슬릿: 피드백 확인 표시(athlete_seen_at)",
          f"update workout_videos set athlete_seen_at=now() where parent_id='{V}' and athlete_seen_at is null returning id",
          uid=B, contains=FB)
out = value(f"select count(*) from workout_videos where parent_id='{V}' and athlete_seen_at is null", uid=B)
results.append((out == "0", "확인 후 새 피드백 0개", out))

# ───────── 5-5. 영상 파일 저장소 ─────────
OBJ = "insert into storage.objects(bucket_id, name) values ('workout-videos','{n}') returning name"
expect_ok("애슬릿: 내 폴더에 영상 파일 업로드", OBJ.format(n=VP), uid=B, contains=VP)
expect_fail("남의 폴더에는 업로드 불가", OBJ.format(n=f"{A}/hack.mp4"), uid=B)
expect_ok("코치: 내 폴더에 피드백 영상 업로드", OBJ.format(n=f"{A}/fb1.mp4"), uid=A, contains="fb1")
expect_ok("코치: 애슬릿 영상 파일 열람 가능",
          f"select count(*) from storage.objects where name='{VP}'", uid=A, contains="1")
expect_ok("애슬릿: 코치 피드백 영상 파일 열람 가능",
          f"select count(*) from storage.objects where name='{A}/fb1.mp4'", uid=B, contains="1")
out = value("select count(*) from storage.objects", uid=C)
results.append((out == "0", "제3자는 영상 파일을 볼 수 없음", out))
out = value(f"with d as (delete from storage.objects where name='{VP}' returning 1) select count(*) from d", uid=A)
results.append((out == "0", "코치는 애슬릿 영상 파일 삭제 불가", out))
expect_ok("저장소: 비공개 + 50MB 제한",
          "select public::text||'/'||file_size_limit from storage.buckets where id='workout-videos'", contains="false/52428800")

# ───────── 6. 공개 설정 / 종료 / 삭제 ─────────
expect_ok("애슬릿: 커뮤니티 공개 켜기",
          f"update coaching_links set is_public=true where id='{L}' returning is_public", uid=B, contains="t")
out = value("select count(*) from coaching_links where is_public and status='active'", uid=C)
results.append((out == "1", "공개된 코칭 관계는 제3자도 볼 수 있음", out))
expect_ok("애슬릿: 코칭 종료",
          f"update coaching_links set status='ended' where id='{L}' returning status", uid=B, contains="ended")
out = value("select count(*) from coaching_links", uid=C)
results.append((out == "0", "종료된 관계는 공개 목록에서 사라짐", out))
expect_fail("종료 후에는 새 프로그램 생성 불가",
            f"insert into programs(athlete_id, title) values ('{B}','x')", uid=A)
expect_ok("종료 후에도 기존 프로그램은 애슬릿이 계속 볼 수 있음",
          f"select count(*) from programs where athlete_id='{B}'", uid=B, contains="1")
out = value(f"with d as (delete from programs where id='{P}' returning 1) select count(*) from d", uid=B)
results.append((out == "0", "애슬릿은 프로그램 삭제 불가", out))
out = value(f"with d as (delete from programs where id='{P}' returning 1) select count(*) from d", uid=A)
results.append((out == "0", "종료 후에는 코치도 프로그램 삭제 불가", out))
run(f"delete from auth.users where id='{B}'")   # 애슬릿 계정 삭제 (연쇄 삭제는 허용)
expect_ok("계정 삭제 시 프로그램·기록·메모·영상 기록도 함께 삭제",
          "select (select count(*) from programs)+(select count(*) from program_days)+(select count(*) from program_exercises)"
          "+(select count(*) from workout_logs)+(select count(*) from exercise_notes)+(select count(*) from day_notes)+(select count(*) from workout_videos)",
          contains="0")

# ───────── 7. 앱이 쓰는 외래키 이름 (PostgREST 조인용) ─────────
expect_ok("조인용 외래키 이름 확인",
          "select string_agg(conname, ',' order by conname) from pg_constraint where conname in "
          "('coaching_links_coach_id_fkey','coaching_links_athlete_id_fkey','programs_athlete_id_fkey','programs_coach_id_fkey')",
          contains="coaching_links_athlete_id_fkey,coaching_links_coach_id_fkey,programs_athlete_id_fkey,programs_coach_id_fkey")

# ───────── 결과 ─────────
passed = sum(1 for r in results if r[0])
for ok, name, detail in results:
    print(("✅" if ok else "❌"), name, ("" if ok else f"\n     → {detail[:300]}"))
print(f"\n{passed}/{len(results)} 통과")
sys.exit(0 if passed == len(results) else 1)
