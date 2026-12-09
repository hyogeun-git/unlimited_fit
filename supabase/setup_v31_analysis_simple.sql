-- v31: 영상 분석 단순화
--  종목: 스쿼트 · 벤치프레스 · 데드리프트 · 바벨 운동 · 덤벨 운동 · 케틀벨 운동 · 맨몸 운동
--  따라갈 곳: plate 원판(지름으로 m/s) / point 움직이는 지점(덤벨·머리 등, 상대 속도)
--  (예전 값들도 그대로 읽을 수 있게 남겨 둬요)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in (
    'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight',
    'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl', 'other'));

alter table public.video_analyses drop constraint if exists video_analyses_track_check;
alter table public.video_analyses add constraint video_analyses_track_check
  check (track is null or track in ('plate', 'point', 'dumbbell', 'body'));

-- 요청 함수의 종목·추적 검사도 새 값 허용
do $$
declare
  src text;
begin
  select pg_get_functiondef('public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text)'::regprocedure)
    into src;
  src := replace(src, $q$'squat', 'bench', 'deadlift', 'pullup', 'pullup_w', 'dip', 'dip_w',
       'db_bench', 'db_press', 'db_row', 'db_curl', 'other')$q$,
                      $q$'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight',
       'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl', 'other')$q$);
  src := replace(src, $q$p_track not in ('plate', 'dumbbell', 'body')$q$, $q$p_track not in ('plate', 'point', 'dumbbell', 'body')$q$);
  execute src;
end;
$$;

notify pgrst, 'reload schema';
