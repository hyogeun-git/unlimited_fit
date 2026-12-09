-- v33: 영상 분석 - 따라갈 곳 "자동(auto)" 추가
--  관절 자동과 직접 찍은 지점(찍었을 때)을 둘 다 해 보고, 더 잘 따라간 쪽을 분석기가 골라요.
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_track_check;
alter table public.video_analyses add constraint video_analyses_track_check
  check (track is null or track in ('plate', 'auto', 'point', 'joint', 'dumbbell', 'body'));

do $$
declare
  src text;
begin
  select pg_get_functiondef('public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text)'::regprocedure)
    into src;
  src := replace(src, $q$p_track not in ('plate', 'point', 'joint', 'dumbbell', 'body')$q$,
                      $q$p_track not in ('plate', 'auto', 'point', 'joint', 'dumbbell', 'body')$q$);
  execute src;
end;
$$;

notify pgrst, 'reload schema';
