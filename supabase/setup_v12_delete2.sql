-- 언리미티드 핏 v12: 삭제 기능 보강
--   1) 메시지: 받은 메시지도 '나에게서 삭제', 대화 내용 전체 지우기(나만)
--   2) 프로그램: 끝난 프로그램 / 끝난 코칭의 프로그램을 코치·애슬릿 각자 삭제
--      (내 목록에서만 사라지고, 둘 다 지우면 기록·영상까지 완전히 삭제)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- ═════════════════════════════════════════════
-- 1) 메시지
-- ═════════════════════════════════════════════
create table if not exists public.message_hidden (
  message_id uuid not null references public.messages (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  hidden_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

alter table public.message_hidden enable row level security;

drop policy if exists "message_hidden: own read" on public.message_hidden;
create policy "message_hidden: own read" on public.message_hidden
  for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists "message_hidden: own insert" on public.message_hidden;
create policy "message_hidden: own insert" on public.message_hidden
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.messages m
                where m.id = message_id and public.is_room_member(m.room_id))
  );

alter table public.chat_reads add column if not exists cleared_at timestamptz;

-- 대화 내용 전체 지우기 (나에게서만, 상대방 화면은 그대로)
create or replace function public.clear_room(p_room uuid)
returns void
language plpgsql security invoker
set search_path = ''
as $$
begin
  if not public.is_room_member(p_room) then
    raise exception '대화방을 찾을 수 없어요.';
  end if;
  insert into public.chat_reads (room_id, user_id, last_read_at, cleared_at)
  values (p_room, (select auth.uid()), now(), now())
  on conflict (room_id, user_id)
    do update set cleared_at = now(), last_read_at = now();
end;
$$;

-- 대화방에서 내가 지운 것: 전체 지운 시각 + 지운 메시지 id
create or replace function public.my_room_state(p_room uuid)
returns table (cleared_at timestamptz, hidden_ids uuid[])
language sql stable security definer
set search_path = ''
as $$
  select (select cr.cleared_at from public.chat_reads cr
          where cr.room_id = p_room and cr.user_id = (select auth.uid())),
         coalesce((select array_agg(h.message_id) from public.message_hidden h
                   join public.messages m on m.id = h.message_id
                   where m.room_id = p_room and h.user_id = (select auth.uid())), '{}')
  where public.is_room_member(p_room);
$$;

-- 대화방 목록: 지운 대화는 미리보기·안 읽은 수에서 제외 (기존 함수 교체)
create or replace function public.my_chat_rooms()
returns table (
  room_id uuid, other_id uuid, other_name text,
  last_message text, last_message_at timestamptz, unread int)
language sql stable security definer
set search_path = ''
as $$
  select r.id,
         o.id,
         coalesce(o.name, ''),
         case when cr.cleared_at is not null and coalesce(r.last_message_at, '-infinity'::timestamptz) <= cr.cleared_at
              then null else r.last_message end,
         r.last_message_at,
         (select count(*)::int from public.messages m
           where m.room_id = r.id
             and m.sender_id <> (select auth.uid())
             and m.created_at > coalesce(cr.last_read_at, '-infinity'::timestamptz)
             and m.created_at > coalesce(cr.cleared_at, '-infinity'::timestamptz)
             and not exists (select 1 from public.message_hidden h
                             where h.message_id = m.id and h.user_id = (select auth.uid())))
  from public.chat_rooms r
  join public.profiles o
    on o.id = case when r.user_a = (select auth.uid()) then r.user_b else r.user_a end
  left join public.chat_reads cr
    on cr.room_id = r.id and cr.user_id = (select auth.uid())
  where (select auth.uid()) in (r.user_a, r.user_b)
    and (cr.hidden_at is null
         or coalesce(r.last_message_at, '-infinity'::timestamptz) > cr.hidden_at)
  order by coalesce(r.last_message_at, r.created_at) desc;
$$;

-- ═════════════════════════════════════════════
-- 2) 프로그램 삭제 (각자)
-- ═════════════════════════════════════════════
create table if not exists public.program_deleted (
  program_id uuid not null references public.programs (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  deleted_at timestamptz not null default now(),
  primary key (program_id, user_id)
);

alter table public.program_deleted enable row level security;

drop policy if exists "program_deleted: own read" on public.program_deleted;
create policy "program_deleted: own read" on public.program_deleted
  for select to authenticated using (user_id = (select auth.uid()));

-- 완전히 지운 프로그램의 영상 파일 목록 (앱이 저장소에서 지운 뒤 정리)
create table if not exists public.video_orphans (
  path text primary key,
  created_at timestamptz not null default now()
);

alter table public.video_orphans enable row level security;  -- 직접 접근 불가 (함수로만)

-- 프로그램 마지막 날 (마지막 주 일요일)
create or replace function public.program_end_date(p_program uuid)
returns date
language sql stable security definer
set search_path = ''
as $$
  select date_trunc('week', pr.start_date)::date
         + coalesce((select max(d.week) from public.program_days d where d.program_id = pr.id), 1) * 7 - 1
  from public.programs pr where pr.id = p_program;
$$;

-- 지울 수 있는지: 프로그램이 끝났거나, 코칭이 끝났거나, 코치가 탈퇴했으면
create or replace function public.can_delete_program_for_me(p_program uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.programs pr
    where pr.id = p_program
      and (select auth.uid()) in (pr.coach_id, pr.athlete_id)
      and (
        public.program_end_date(pr.id) < (now() at time zone 'Asia/Seoul')::date
        or pr.coach_id is null
        or not exists (select 1 from public.coaching_links l
                       where l.coach_id = pr.coach_id and l.athlete_id = pr.athlete_id
                         and l.status = 'active')
      )
  );
$$;

-- 내 목록에서 삭제. 상대도 이미 지웠으면(또는 상대가 탈퇴) 완전히 삭제
-- 반환: 'mine' (나만) / 'all' (완전히)
create or replace function public.delete_program_for_me(p_program uuid)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_pr public.programs%rowtype;
  v_other uuid;
begin
  select * into v_pr from public.programs where id = p_program;
  if not found or v_uid is null or v_uid not in (coalesce(v_pr.coach_id, '00000000-0000-0000-0000-000000000000'::uuid), v_pr.athlete_id) then
    raise exception '프로그램을 찾을 수 없어요.';
  end if;
  if not public.can_delete_program_for_me(p_program) then
    raise exception '진행 중이거나 예정인 프로그램은 프로그램이 끝나거나 코칭이 종료된 뒤에 지울 수 있어요. 지금은 숨기기를 사용해 주세요.';
  end if;

  insert into public.program_deleted (program_id, user_id) values (p_program, v_uid)
  on conflict do nothing;

  v_other := case when v_uid = v_pr.athlete_id then v_pr.coach_id else v_pr.athlete_id end;
  if v_other is null or exists (select 1 from public.program_deleted
                                where program_id = p_program and user_id = v_other) then
    -- 둘 다 지움 → 영상 파일 목록을 남기고 완전히 삭제
    insert into public.video_orphans (path)
    select v.storage_path from public.workout_videos v
    where v.program_id = p_program and v.storage_path is not null
    on conflict do nothing;
    perform set_config('uf.system', 'on', true);
    delete from public.programs where id = p_program;
    perform set_config('uf.system', '', true);
    return 'all';
  end if;
  return 'mine';
end;
$$;

-- 지울 영상 파일 목록 (누구나 정리를 도울 수 있게, 경로만 알려줌)
create or replace function public.orphan_video_paths()
returns setof text
language sql stable security definer
set search_path = ''
as $$
  select path from public.video_orphans order by created_at limit 100;
$$;

-- 저장소에서 실제로 지워진 파일은 목록에서 정리
create or replace function public.clear_orphan_paths()
returns int
language plpgsql security definer
set search_path = ''
as $$
declare n int;
begin
  delete from public.video_orphans o
  where not exists (select 1 from storage.objects s
                    where s.bucket_id = 'workout-videos' and s.name = o.path);
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.is_orphan_video(p_name text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.video_orphans where path = p_name);
$$;

-- 완전히 삭제된 프로그램의 영상 파일은 로그인한 사용자 누구나 저장소에서 지울 수 있음
-- (지우려면 '보이기'도 해야 해서 읽기 정책도 함께)
drop policy if exists "videos bucket: read orphans" on storage.objects;
create policy "videos bucket: read orphans" on storage.objects
  for select to authenticated
  using (bucket_id = 'workout-videos' and public.is_orphan_video(name));

drop policy if exists "videos bucket: delete orphans" on storage.objects;
create policy "videos bucket: delete orphans" on storage.objects
  for delete to authenticated
  using (bucket_id = 'workout-videos' and public.is_orphan_video(name));

-- 서버 함수가 허락한 프로그램 삭제는 기록 잠금 통과 (기존 함수 교체)
create or replace function public.prevent_logged_delete()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if pg_trigger_depth() > 1 then
    return old;  -- 상위 삭제에 딸린 연쇄 삭제(계정 삭제 등)
  end if;
  if coalesce(current_setting('uf.system', true), '') = 'on' then
    return old;  -- 서버 함수가 허락한 삭제 (코치·애슬릿 둘 다 지운 프로그램)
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

notify pgrst, 'reload schema';
