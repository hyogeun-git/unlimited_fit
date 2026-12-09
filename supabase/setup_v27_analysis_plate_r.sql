-- v27: 영상 분석 정확도 개선 - 원판 크기(반지름)를 사용자가 직접 표시
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 원판 세로 반지름 (영상 높이 대비 비율). 대각선 영상에서도 세로 길이는 그대로라 자 역할
alter table public.video_analyses add column if not exists bar_r real;
alter table public.video_analyses drop constraint if exists video_analyses_bar_r_check;
alter table public.video_analyses add constraint video_analyses_bar_r_check
  check (bar_r is null or bar_r between 0.005 and 0.5);

-- 분석 요청: p_bar_r 추가 (예전 함수는 지움)
drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean);
create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true, p_bar_r real default null)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_ok boolean;
  v_id uuid;
begin
  if v_me is null then
    raise exception '로그인이 필요해요.';
  end if;
  select (v.athlete_id = v_me
          or (v.coach_id = v_me and public.can_coach_view_records(v.program_id)))
         and v.storage_path is not null
    into v_ok
  from public.workout_videos v where v.id = p_video;
  if not coalesce(v_ok, false) then
    raise exception '이 영상은 분석할 수 없어요.';
  end if;
  if p_bar_x is null or p_bar_y is null or p_bar_x not between 0 and 1 or p_bar_y not between 0 and 1 then
    raise exception '원판 가운데를 영상에서 눌러 주세요.';
  end if;
  if p_bar_r is not null and p_bar_r not between 0.005 and 0.5 then
    raise exception '원판 크기를 다시 표시해 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose, bar_r)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true), p_bar_r)
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose, bar_r = excluded.bar_r,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real) to authenticated;

-- 워커가 가져가는 값에 bar_r 추가 (돌려주는 모양이 바뀌어서 지우고 다시 만듦)
drop function if exists public.claim_video_analysis();
create or replace function public.claim_video_analysis()
returns table (id uuid, video_id uuid, storage_path text, bar_x real, bar_y real,
               bar_t_ms int, plate_m real, want_pose boolean, bar_r real)
language plpgsql security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select a.id into v_id
  from public.video_analyses a
  where (a.status = 'queued'
         or (a.status = 'processing' and a.started_at < now() - interval '10 minutes'))
    and a.attempts < 3
  order by a.created_at
  for update skip locked
  limit 1;
  if v_id is null then
    return;
  end if;
  update public.video_analyses
     set status = 'processing', started_at = now(), attempts = attempts + 1
   where video_analyses.id = v_id;
  return query
    select a.id, a.video_id, v.storage_path, a.bar_x, a.bar_y, a.bar_t_ms, a.plate_m, a.want_pose, a.bar_r
    from public.video_analyses a join public.workout_videos v on v.id = a.video_id
    where a.id = v_id;
end;
$$;
revoke execute on function public.claim_video_analysis() from public, anon, authenticated;
grant execute on function public.claim_video_analysis() to service_role;

notify pgrst, 'reload schema';
