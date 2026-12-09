-- 언리미티드 핏 v6: 코치-애슬릿 관계 운영 규칙
--  ① 코치 초대 코드          ④ 기록 있는 종목·요일·프로그램 삭제 잠금 + 프로그램 수정 알림
--  ⑤ 코치 종료 사유 · 요금제 환불 규정
--  ⑥ 종료 후: 코치는 프로그램 수정 불가, 애슬릿 기록·영상은 30일간 읽기 전용
--  ⑦ 차단 · 거절 후 7일 재신청 대기 · 문의 메시지 받기 설정
--  ⑧ 코칭 인원 공개 설정      ⑨ 영상 삭제해도 코치 피드백 보존
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- ═════════════════════════════════════════════
-- 컬럼 추가
-- ═════════════════════════════════════════════
alter table public.coaching_links add column if not exists ended_at timestamptz;
alter table public.coaching_links add column if not exists ended_by uuid references public.profiles (id) on delete set null;
alter table public.coaching_links add column if not exists end_reason text;
alter table public.coaching_links add column if not exists rejected_at timestamptz;

alter table public.profiles add column if not exists accept_inquiries boolean not null default true;
alter table public.profiles add column if not exists show_athlete_count boolean not null default true;

alter table public.coach_plans add column if not exists refund_policy text;

alter table public.workout_videos add column if not exists deleted_at timestamptz;
alter table public.workout_videos drop constraint if exists workout_videos_check;
alter table public.workout_videos drop constraint if exists workout_videos_content_check;
alter table public.workout_videos add constraint workout_videos_content_check
  check (storage_path is not null or note is not null or deleted_at is not null);

-- 시스템 처리(초대 수락 등) 중인지
create or replace function public.uf_system()
returns boolean language sql stable set search_path = '' as $$
  select coalesce(current_setting('uf.system', true), '') = 'on';
$$;

-- ═════════════════════════════════════════════
-- ⑦ 차단
-- ═════════════════════════════════════════════
create table if not exists public.coach_blocks (
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  athlete_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (coach_id, athlete_id),
  check (coach_id <> athlete_id)
);

alter table public.coach_blocks enable row level security;

drop policy if exists "blocks: coach own" on public.coach_blocks;
create policy "blocks: coach own" on public.coach_blocks
  for all to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid()));

create or replace function public.is_blocked(p_coach uuid, p_athlete uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.coach_blocks where coach_id = p_coach and athlete_id = p_athlete);
$$;

-- 두 사람 사이에 차단이 있는지 (어느 쪽이든)
create or replace function public.is_blocked_pair(p_a uuid, p_b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_blocked(p_a, p_b) or public.is_blocked(p_b, p_a);
$$;

-- ═════════════════════════════════════════════
-- 코칭 관계 규칙 (상태 변경 검사) — 기존 함수 교체
-- ═════════════════════════════════════════════
create or replace function public.guard_coaching_link_status()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  new.updated_at := now();

  if new.status is distinct from old.status then
    if not public.uf_system() then
      -- 애슬릿은 수락(active)·거절(rejected)로 바꿀 수 없음
      if v_uid is distinct from old.coach_id and new.status not in ('pending', 'ended') then
        raise exception '코치만 신청을 수락하거나 거절할 수 있어요.';
      end if;
      -- 재신청 규칙
      if new.status = 'pending' and v_uid = old.athlete_id then
        if public.is_blocked(old.coach_id, old.athlete_id) then
          raise exception '이 코치에게는 신청할 수 없어요.';
        end if;
        if old.status = 'rejected' and old.rejected_at > now() - interval '7 days' then
          raise exception '거절된 신청은 7일 뒤(%)부터 다시 할 수 있어요.',
            to_char((old.rejected_at + interval '7 days') at time zone 'Asia/Seoul', 'MM/DD');
        end if;
      end if;
      -- 코치가 진행 중인 코칭을 끝낼 때는 사유 필수
      if new.status = 'ended' and v_uid = old.coach_id and old.status = 'active'
         and coalesce(trim(new.end_reason), '') = '' then
        raise exception '종료 사유를 입력해 주세요.';
      end if;
    end if;

    -- 상태별 기록
    if new.status = 'ended' then
      new.ended_at := now();
      new.ended_by := v_uid;
    elsif new.status = 'rejected' then
      new.rejected_at := now();
    elsif new.status in ('pending', 'active') then
      new.ended_at := null;
      new.ended_by := null;
      new.end_reason := null;
    end if;
  end if;
  return new;
end;
$$;

-- 차단된 애슬릿은 새로 신청 불가
create or replace function public.guard_coaching_link_insert()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if not public.uf_system() and public.is_blocked(new.coach_id, new.athlete_id) then
    raise exception '이 코치에게는 신청할 수 없어요.';
  end if;
  return new;
end;
$$;

drop trigger if exists coaching_link_insert_guard on public.coaching_links;
create trigger coaching_link_insert_guard
  before insert on public.coaching_links
  for each row execute procedure public.guard_coaching_link_insert();

-- 알림 (초대 수락 · 종료 사유 반영) — 기존 함수 교체
create or replace function public.on_coaching_link_change()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_invite boolean := coalesce(current_setting('uf.invite', true), '') = 'on';
begin
  if v_invite then
    perform public.notify(new.coach_id, 'accepted', 'coach', '초대를 수락했어요',
      public.profile_name(new.athlete_id) || '님이 초대 코드로 코칭을 시작했어요.', 'coaching', new.id);
    return new;
  end if;

  if tg_op = 'INSERT' then
    perform public.notify(new.coach_id, 'request', 'coach', '새 코칭 신청',
      public.profile_name(new.athlete_id) || '님이 코칭을 신청했어요.', 'coaching', new.id);
  elsif new.status is distinct from old.status then
    if new.status = 'pending' then
      perform public.notify(new.coach_id, 'request', 'coach', '새 코칭 신청',
        public.profile_name(new.athlete_id) || '님이 다시 코칭을 신청했어요.', 'coaching', new.id);
    elsif new.status = 'active' then
      perform public.notify(new.athlete_id, 'accepted', 'athlete', '코칭이 시작됐어요',
        public.profile_name(new.coach_id) || ' 코치가 신청을 수락했어요.', 'coaching', new.id);
    elsif new.status = 'rejected' then
      perform public.notify(new.athlete_id, 'rejected', 'athlete', '코칭 신청이 거절됐어요',
        public.profile_name(new.coach_id) || ' 코치가 신청을 거절했어요.', 'coaching', new.id);
    elsif new.status = 'ended' then
      if new.ended_by = new.coach_id then
        perform public.notify(new.athlete_id, 'ended', 'athlete', '코칭이 종료됐어요',
          public.profile_name(new.coach_id) || ' 코치가 코칭을 종료했어요.'
          || coalesce(' 사유: ' || nullif(trim(new.end_reason), ''), '')
          || ' 받은 프로그램과 내 기록은 계속 볼 수 있어요.', 'coaching', new.id);
      else
        perform public.notify(new.coach_id, 'ended', 'coach',
          case when old.status = 'pending' then '코칭 신청이 취소됐어요' else '코칭이 종료됐어요' end,
          public.profile_name(new.athlete_id) || '님'
          || case when old.status = 'pending' then '이 신청을 취소했어요.'
                  else '과의 코칭이 종료됐어요.' || coalesce(' 사유: ' || nullif(trim(new.end_reason), ''), '')
                       || ' 기록은 30일 동안 읽기 전용으로 볼 수 있어요.' end,
          'coaching', new.id);
      end if;
    end if;
  end if;
  return new;
end;
$$;

-- ═════════════════════════════════════════════
-- ① 코치 초대 코드
-- ═════════════════════════════════════════════
create table if not exists public.coach_invites (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  plan_id uuid references public.coach_plans (id) on delete set null,
  expires_at timestamptz not null default now() + interval '7 days',
  used_by uuid references public.profiles (id) on delete set null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.coach_invites enable row level security;

drop policy if exists "invites: coach read own" on public.coach_invites;
create policy "invites: coach read own" on public.coach_invites
  for select to authenticated
  using (coach_id = (select auth.uid()));

drop policy if exists "invites: coach delete own" on public.coach_invites;
create policy "invites: coach delete own" on public.coach_invites
  for delete to authenticated
  using (coach_id = (select auth.uid()));

-- 초대 코드 만들기 (코치). 6자리, 7일 유효, 1회용
create or replace function public.create_invite(p_plan uuid default null)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  v_code text;
begin
  if (select auth.uid()) is null then
    raise exception '로그인이 필요해요.';
  end if;
  if p_plan is not null and not exists (
    select 1 from public.coach_plans where id = p_plan and coach_id = (select auth.uid())) then
    raise exception '내 요금제가 아니에요.';
  end if;
  loop
    v_code := upper(substr(md5(gen_random_uuid()::text), 1, 6));
    exit when not exists (select 1 from public.coach_invites where code = v_code);
  end loop;
  insert into public.coach_invites (code, coach_id, plan_id)
  values (v_code, (select auth.uid()), p_plan);
  return v_code;
end;
$$;

-- 초대 코드 입력 (애슬릿) → 바로 코칭 시작
create or replace function public.accept_invite(p_code text)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_inv public.coach_invites%rowtype;
  v_link uuid;
begin
  select * into v_inv from public.coach_invites
   where code = upper(trim(p_code)) for update;
  if v_inv.id is null then
    raise exception '초대 코드를 찾을 수 없어요.';
  end if;
  if v_inv.used_by is not null then
    raise exception '이미 사용된 초대 코드예요.';
  end if;
  if v_inv.expires_at < now() then
    raise exception '기간이 지난 초대 코드예요. 코치에게 새 코드를 받아 주세요.';
  end if;
  if v_inv.coach_id = v_me then
    raise exception '내가 만든 초대 코드는 쓸 수 없어요.';
  end if;
  if public.is_blocked(v_inv.coach_id, v_me) then
    raise exception '이 코치에게는 신청할 수 없어요.';
  end if;

  perform set_config('uf.system', 'on', true);
  perform set_config('uf.invite', 'on', true);

  select id into v_link from public.coaching_links
   where coach_id = v_inv.coach_id and athlete_id = v_me;
  if v_link is null then
    insert into public.coaching_links (coach_id, athlete_id, status, plan_id, message)
    values (v_inv.coach_id, v_me, 'active', v_inv.plan_id, '초대 코드로 시작')
    returning id into v_link;
  else
    update public.coaching_links
       set status = 'active', plan_id = coalesce(v_inv.plan_id, plan_id), message = '초대 코드로 시작'
     where id = v_link;
  end if;

  update public.coach_invites set used_by = v_me, used_at = now() where id = v_inv.id;

  perform set_config('uf.system', 'off', true);
  perform set_config('uf.invite', 'off', true);
  return v_link;
end;
$$;

-- ═════════════════════════════════════════════
-- ⑥ 종료 후 권한
-- ═════════════════════════════════════════════
-- 프로그램 수정: 코칭 중일 때만
create or replace function public.can_edit_program(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs pr
    join public.coaching_links l on l.coach_id = pr.coach_id and l.athlete_id = pr.athlete_id
    where pr.id = p_program and pr.coach_id = (select auth.uid()) and l.status = 'active'
  );
$$;

-- 애슬릿 기록 열람(코치): 코칭 중이거나, 종료 후 30일 이내
create or replace function public.can_coach_view_records(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs pr
    join public.coaching_links l on l.coach_id = pr.coach_id and l.athlete_id = pr.athlete_id
    where pr.id = p_program and pr.coach_id = (select auth.uid())
      and (l.status = 'active' or (l.status = 'ended' and l.ended_at > now() - interval '30 days'))
  );
$$;

drop policy if exists "programs: coach update" on public.programs;
create policy "programs: coach update" on public.programs
  for update to authenticated
  using (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id))
  with check (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id));

drop policy if exists "programs: coach delete" on public.programs;
create policy "programs: coach delete" on public.programs
  for delete to authenticated
  using (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id));

drop policy if exists "logs: read" on public.workout_logs;
create policy "logs: read" on public.workout_logs
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_coach_view_records(public.program_of_exercise(exercise_id))
  );

drop policy if exists "ex notes: read" on public.exercise_notes;
create policy "ex notes: read" on public.exercise_notes
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_coach_view_records(public.program_of_exercise(exercise_id))
  );

drop policy if exists "day notes: read" on public.day_notes;
create policy "day notes: read" on public.day_notes
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_coach_view_records(public.program_of_day(day_id))
  );

drop policy if exists "videos: read" on public.workout_videos;
create policy "videos: read" on public.workout_videos
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or (coach_id = (select auth.uid()) and public.can_coach_view_records(program_id))
  );

-- 피드백은 코칭 중일 때만
drop policy if exists "videos: insert" on public.workout_videos;
create policy "videos: insert" on public.workout_videos
  for insert to authenticated
  with check (
    uploader_id = (select auth.uid())
    and (
      (kind = 'workout' and uploader_id = athlete_id and parent_id is null)
      or (kind = 'feedback' and uploader_id = coach_id and parent_id is not null
          and public.is_active_coach_of(athlete_id))
    )
  );

-- ═════════════════════════════════════════════
-- ⑨ 영상: 본인 것만 내용 변경, 삭제는 '삭제됨' 처리 (피드백 보존)
-- ═════════════════════════════════════════════
create or replace function public.guard_video_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- 누구도 바꿀 수 없는 칸
  new.program_id := old.program_id;
  new.exercise_id := old.exercise_id;
  new.athlete_id := old.athlete_id;
  new.coach_id := old.coach_id;
  new.uploader_id := old.uploader_id;
  new.kind := old.kind;
  new.parent_id := old.parent_id;
  new.created_at := old.created_at;
  -- 내용은 올린 사람만
  if not public.uf_system() and (select auth.uid()) is distinct from old.uploader_id then
    new.storage_path := old.storage_path;
    new.note := old.note;
    new.set_no := old.set_no;
    new.deleted_at := old.deleted_at;
  end if;
  return new;
end;
$$;

drop trigger if exists workout_videos_guard on public.workout_videos;
create trigger workout_videos_guard
  before update on public.workout_videos
  for each row execute procedure public.guard_video_update();

-- 내 영상 삭제: 운동 영상은 '삭제됨'으로 남기고(피드백 보존) 파일 경로를 돌려줌, 피드백은 완전히 삭제
create or replace function public.delete_my_video(p_video uuid)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  v public.workout_videos%rowtype;
begin
  select * into v from public.workout_videos where id = p_video;
  if v.id is null or v.uploader_id is distinct from (select auth.uid()) then
    raise exception '내가 올린 영상만 지울 수 있어요.';
  end if;
  if v.kind = 'feedback' then
    delete from public.workout_videos where id = v.id;
  else
    perform set_config('uf.system', 'on', true);
    update public.workout_videos
       set storage_path = null, deleted_at = now()
     where id = v.id;
    perform set_config('uf.system', 'off', true);
  end if;
  return v.storage_path;  -- 앱이 저장소에서 파일 삭제
end;
$$;

-- ═════════════════════════════════════════════
-- ④ 기록이 있으면 삭제 잠금 (계정 삭제 등 연쇄 삭제는 허용)
-- ═════════════════════════════════════════════
create or replace function public.exercise_has_records(p_ex uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.workout_logs where exercise_id = p_ex)
      or exists (select 1 from public.exercise_notes where exercise_id = p_ex)
      or exists (select 1 from public.workout_videos where exercise_id = p_ex and kind = 'workout');
$$;

create or replace function public.prevent_logged_delete()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if pg_trigger_depth() > 1 then
    return old;  -- 상위 삭제에 딸린 연쇄 삭제(계정 삭제 등)
  end if;
  if tg_table_name = 'program_exercises' then
    if public.exercise_has_records(old.id) then
      raise exception '애슬릿 기록이 있는 종목은 지울 수 없어요. (내용 수정은 가능해요)';
    end if;
  elsif tg_table_name = 'program_days' then
    if exists (select 1 from public.day_notes where day_id = old.id)
       or exists (select 1 from public.program_exercises e
                  where e.day_id = old.id and public.exercise_has_records(e.id)) then
      raise exception '애슬릿 기록이 있는 날은 지울 수 없어요.';
    end if;
  elsif tg_table_name = 'programs' then
    if exists (select 1 from public.program_days d
               join public.program_exercises e on e.day_id = d.id
               where d.program_id = old.id and public.exercise_has_records(e.id))
       or exists (select 1 from public.program_days d
                  join public.day_notes n on n.day_id = d.id
                  where d.program_id = old.id) then
      raise exception '애슬릿 기록이 있는 프로그램은 지울 수 없어요. 대신 숨기기를 사용해 주세요.';
    end if;
  end if;
  return old;
end;
$$;

drop trigger if exists program_exercises_keep_records on public.program_exercises;
create trigger program_exercises_keep_records
  before delete on public.program_exercises
  for each row execute procedure public.prevent_logged_delete();

drop trigger if exists program_days_keep_records on public.program_days;
create trigger program_days_keep_records
  before delete on public.program_days
  for each row execute procedure public.prevent_logged_delete();

drop trigger if exists programs_keep_records on public.programs;
create trigger programs_keep_records
  before delete on public.programs
  for each row execute procedure public.prevent_logged_delete();

-- 기록이 있는 종목 id 목록 (편집기에서 잠금 표시용)
create or replace function public.recorded_exercise_ids(p_program uuid)
returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select e.id
  from public.program_exercises e
  join public.program_days d on d.id = e.day_id
  join public.programs pr on pr.id = d.program_id
  where d.program_id = p_program
    and (select auth.uid()) in (pr.coach_id, pr.athlete_id)
    and public.exercise_has_records(e.id);
$$;

-- 프로그램이 바뀌면 애슬릿에게 알림 (30분에 한 번만)
create or replace function public.on_program_update()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.notifications
    where user_id = new.athlete_id and link_id = new.id
      and kind in ('program', 'program_updated')
      and created_at > now() - interval '30 minutes'
  ) then
    perform public.notify(new.athlete_id, 'program_updated', 'athlete', '프로그램이 수정됐어요',
      public.profile_name(new.coach_id) || ' 코치가 "' || new.title || '" 프로그램을 수정했어요.',
      'program', new.id);
  end if;
  return new;
end;
$$;

drop trigger if exists programs_update_notify on public.programs;
create trigger programs_update_notify
  after update on public.programs
  for each row execute procedure public.on_program_update();

-- ═════════════════════════════════════════════
-- ⑦ 메시지: 차단 · 문의 받기 설정 반영 — 기존 함수 교체
-- ═════════════════════════════════════════════
create or replace function public.can_chat_with(p_other uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_other is distinct from (select auth.uid())
    and not public.is_blocked_pair((select auth.uid()), p_other)
    and (
      exists (
        select 1 from public.coaching_links
        where (coach_id = (select auth.uid()) and athlete_id = p_other)
           or (athlete_id = (select auth.uid()) and coach_id = p_other)
      )
      or exists (select 1 from public.profiles
                 where id = p_other and coach_enabled and accept_inquiries)
    );
$$;

create or replace function public.room_blocked(p_room uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.chat_rooms r
    where r.id = p_room and public.is_blocked_pair(r.user_a, r.user_b)
  );
$$;

drop policy if exists "messages: members send" on public.messages;
create policy "messages: members send" on public.messages
  for insert to authenticated
  with check (
    sender_id = (select auth.uid())
    and public.is_room_member(room_id)
    and not public.room_blocked(room_id)
  );

-- ═════════════════════════════════════════════
-- ⑧ 코칭 인원 공개 설정 반영 — 기존 함수 교체
-- ═════════════════════════════════════════════
create or replace function public.coach_stats()
returns table (coach_id uuid, active_count int, public_count int)
language sql stable security definer
set search_path = ''
as $$
  select p.id,
         case when p.show_athlete_count or p.id = (select auth.uid()) then
           (select count(*)::int from public.coaching_links l where l.coach_id = p.id and l.status = 'active')
         end,
         (select count(*)::int from public.coaching_links l where l.coach_id = p.id and l.status = 'active' and l.is_public)
  from public.profiles p
  where p.coach_enabled;
$$;

notify pgrst, 'reload schema';
