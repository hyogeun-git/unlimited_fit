-- v32: 영상 분석 - 종목에 머신 운동·기타 추가, 따라갈 곳에 "관절 자동" 추가
--  joint: 스켈레톤에서 가장 크게 움직이는 관절(손목·팔꿈치·머리·엉덩이 등)을 자동으로 따라감
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in (
    'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine', 'other',
    'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl'));

alter table public.video_analyses drop constraint if exists video_analyses_track_check;
alter table public.video_analyses add constraint video_analyses_track_check
  check (track is null or track in ('plate', 'point', 'joint', 'dumbbell', 'body'));

do $$
declare
  src text;
begin
  select pg_get_functiondef('public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text)'::regprocedure)
    into src;
  src := replace(src, $q$'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight',
       'pullup'$q$, $q$'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine',
       'pullup'$q$);
  src := replace(src, $q$p_track not in ('plate', 'point', 'dumbbell', 'body')$q$,
                      $q$p_track not in ('plate', 'point', 'joint', 'dumbbell', 'body')$q$);
  execute src;
end;
$$;

notify pgrst, 'reload schema';
