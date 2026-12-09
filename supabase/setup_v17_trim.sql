-- 언리미티드 핏 v17: 영상 앞뒤 자르기 (구간 지정)
--   파일은 그대로 두고, 재생할 구간(시작·끝)을 저장 → 앱·웹·PC 어디서나 그 구간만 재생
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.workout_videos add column if not exists trim_start_ms int;
alter table public.workout_videos add column if not exists trim_end_ms int;

do $$ begin
  alter table public.workout_videos add constraint workout_videos_trim_check
    check (
      (trim_start_ms is null or trim_start_ms >= 0)
      and (trim_end_ms is null or trim_end_ms > coalesce(trim_start_ms, 0))
    );
exception when duplicate_object then null; end $$;

-- 구간은 올린 사람만 바꿀 수 있게 (기존 함수 교체)
create or replace function public.guard_video_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if pg_trigger_depth() > 1 then
    return new;  -- 계정 삭제로 인한 연쇄 변경
  end if;
  new.program_id := old.program_id;
  new.exercise_id := old.exercise_id;
  new.athlete_id := old.athlete_id;
  new.coach_id := old.coach_id;
  new.uploader_id := old.uploader_id;
  new.kind := old.kind;
  new.parent_id := old.parent_id;
  new.created_at := old.created_at;
  if not public.uf_system() and (select auth.uid()) is distinct from old.uploader_id then
    new.storage_path := old.storage_path;
    new.note := old.note;
    new.set_no := old.set_no;
    new.deleted_at := old.deleted_at;
    new.trim_start_ms := old.trim_start_ms;
    new.trim_end_ms := old.trim_end_ms;
  end if;
  return new;
end;
$$;

notify pgrst, 'reload schema';
