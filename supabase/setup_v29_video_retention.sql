-- v29: 오래된 영상 자동 정리
--  보관 기간(90일)이 지난 운동 영상 파일 + 분석 좌표 파일만 지우고,
--  기록 · 코치 피드백 글 · 분석 요약(렙별 속도, VBT)은 그대로 남겨요.
--  실제 파일 삭제는 Edge Function "video-retention" 이 하루 한 번 해요 (저장소 API로 지워야 파일이 진짜 지워짐).
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.workout_videos add column if not exists expired_at timestamptz;          -- 파일 정리된 때
alter table public.workout_videos add column if not exists expiry_notified_at timestamptz;  -- 7일 전 안내 보낸 때

-- 보관 기간 (일). 바꾸려면 숫자만 고치고 앱의 AppConfig.videoRetentionDays 도 같이 맞춰 주세요.
create or replace function public.video_retention_days()
returns int language sql immutable as $$ select 90 $$;

-- 정리할 영상 목록 (서버 전용)
create or replace function public.expired_video_files(p_limit int default 100)
returns table (video_id uuid, storage_path text, analysis_path text)
language sql stable security definer
set search_path = ''
as $$
  select v.id, v.storage_path, a.data_path
  from public.workout_videos v
  left join public.video_analyses a on a.video_id = v.id
  where v.storage_path is not null
    and v.expired_at is null
    and v.created_at < now() - make_interval(days => public.video_retention_days())
  order by v.created_at
  limit greatest(1, least(coalesce(p_limit, 100), 500));
$$;
revoke execute on function public.expired_video_files(int) from public, anon, authenticated;
grant execute on function public.expired_video_files(int) to service_role;

-- 파일을 지운 뒤 표시 (서버 전용). 분석은 좌표 파일 경로만 지우고 요약은 남김
create or replace function public.mark_videos_expired(p_ids uuid[])
returns int
language plpgsql security definer
set search_path = ''
as $$
declare
  n int;
begin
  update public.workout_videos set expired_at = now()
   where id = any(p_ids) and expired_at is null;
  get diagnostics n = row_count;
  update public.video_analyses set data_path = null where video_id = any(p_ids);
  return n;
end;
$$;
revoke execute on function public.mark_videos_expired(uuid[]) from public, anon, authenticated;
grant execute on function public.mark_videos_expired(uuid[]) to service_role;

-- 정리 7일 전 안내 (서버 전용). 선수마다 한 번에 묶어서 알림
create or replace function public.notify_video_expiry()
returns int
language plpgsql security definer
set search_path = ''
as $$
declare
  r record;
  total int := 0;
begin
  for r in
    select v.athlete_id, count(*)::int as n, array_agg(v.id) as ids
    from public.workout_videos v
    where v.storage_path is not null
      and v.expired_at is null
      and v.expiry_notified_at is null
      and v.athlete_id is not null
      and v.created_at < now() - make_interval(days => public.video_retention_days() - 7)
    group by v.athlete_id
  loop
    perform public.notify(r.athlete_id, 'video', 'athlete',
      '⌛ 영상 보관 기간 안내',
      '운동 영상 ' || r.n || '개가 7일 뒤 정리돼요. 기록·피드백·속도 분석 결과는 그대로 남아요.',
      null, null);
    update public.workout_videos set expiry_notified_at = now() where id = any(r.ids);
    total := total + r.n;
  end loop;
  return total;
end;
$$;
revoke execute on function public.notify_video_expiry() from public, anon, authenticated;
grant execute on function public.notify_video_expiry() to service_role;

-- 정리된 영상은 분석 요청 불가
drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real);
create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true, p_bar_r real default null,
  p_exercise text default null, p_camera text default null)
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
         and v.expired_at is null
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
  if p_exercise is not null and p_exercise not in ('squat', 'bench', 'deadlift', 'other') then
    raise exception '종목을 다시 골라 주세요.';
  end if;
  if p_camera is not null and p_camera not in ('side', 'diagonal', 'front', 'head') then
    raise exception '카메라 방향을 다시 골라 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose,
                                     bar_r, exercise, camera)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true), p_bar_r, p_exercise, p_camera)
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose, bar_r = excluded.bar_r,
        exercise = excluded.exercise, camera = excluded.camera,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text) to authenticated;


notify pgrst, 'reload schema';
