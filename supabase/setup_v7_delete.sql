-- 언리미티드 핏 v7: 삭제 기능 보강
--  · 내가 보낸 메시지 삭제 / 대화방 숨기기
--  · 회원 탈퇴 (진행 중인 코칭이 있으면 먼저 종료)
--  · 코치가 탈퇴해도 애슬릿이 받은 프로그램·기록·영상은 남김
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- ═════════════════════════════════════════════
-- 1) 메시지 삭제 (내가 보낸 것만)
-- ═════════════════════════════════════════════
drop policy if exists "messages: delete own" on public.messages;
create policy "messages: delete own" on public.messages
  for delete to authenticated
  using (sender_id = (select auth.uid()));

-- 지운 뒤 대화방 '마지막 메시지' 다시 계산
create or replace function public.on_message_delete()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  update public.chat_rooms r
     set last_message = m.body_preview, last_message_at = m.created_at
    from (
      select left(body, 100) as body_preview, created_at
      from public.messages where room_id = old.room_id
      order by created_at desc limit 1
    ) m
   where r.id = old.room_id;
  if not found then
    update public.chat_rooms set last_message = null, last_message_at = null
     where id = old.room_id
       and not exists (select 1 from public.messages where room_id = old.room_id);
  end if;
  return old;
end;
$$;

drop trigger if exists messages_after_delete on public.messages;
create trigger messages_after_delete
  after delete on public.messages
  for each row execute procedure public.on_message_delete();

-- ═════════════════════════════════════════════
-- 2) 대화방 숨기기 (새 메시지가 오면 다시 보임)
-- ═════════════════════════════════════════════
alter table public.chat_reads add column if not exists hidden_at timestamptz;

create or replace function public.hide_room(p_room uuid)
returns void
language plpgsql security invoker
set search_path = ''
as $$
begin
  insert into public.chat_reads (room_id, user_id, last_read_at, hidden_at)
  values (p_room, (select auth.uid()), now(), now())
  on conflict (room_id, user_id)
    do update set hidden_at = now(), last_read_at = now();
end;
$$;

-- 내 대화방 목록 — 숨긴 방 제외 (기존 함수 교체)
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
         r.last_message,
         r.last_message_at,
         (select count(*)::int from public.messages m
           where m.room_id = r.id
             and m.sender_id <> (select auth.uid())
             and m.created_at > coalesce(cr.last_read_at, '-infinity'::timestamptz))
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
-- 3) 코치가 탈퇴해도 애슬릿 데이터 보존
--    (프로그램·운동 영상의 코치 칸만 비움)
-- ═════════════════════════════════════════════
alter table public.programs alter column coach_id drop not null;
alter table public.programs drop constraint if exists programs_coach_id_fkey;
alter table public.programs add constraint programs_coach_id_fkey
  foreign key (coach_id) references public.profiles (id) on delete set null;

alter table public.workout_videos drop constraint if exists workout_videos_coach_id_fkey;
alter table public.workout_videos add constraint workout_videos_coach_id_fkey
  foreign key (coach_id) references public.profiles (id) on delete set null;

-- 영상 보호 규칙: 계정 삭제 등 연쇄 변경(코치 칸 비우기)은 통과 (기존 함수 교체)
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
  end if;
  return new;
end;
$$;

-- 코치가 빠지면서 바뀐 경우엔 '프로그램 수정' 알림 보내지 않음 (기존 함수 교체)
create or replace function public.on_program_update()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.coach_id is null or new.coach_id is distinct from old.coach_id then
    return new;
  end if;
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

-- ═════════════════════════════════════════════
-- 4) 회원 탈퇴
--    · 코치로서 진행 중인 코칭이 있으면 먼저 종료해야 함
--    · 내 계정과 내가 만든 데이터 삭제 (애슬릿이 받은 프로그램·기록은 남음)
--    · 영상 파일은 앱이 먼저 저장소에서 지움
-- ═════════════════════════════════════════════
create or replace function public.delete_my_account()
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
begin
  if v_me is null then
    raise exception '로그인이 필요해요.';
  end if;
  if exists (select 1 from public.coaching_links where coach_id = v_me and status = 'active') then
    raise exception '코칭 중인 애슬릿이 있어요. 코치 모드에서 코칭을 먼저 종료해 주세요.';
  end if;
  delete from auth.users where id = v_me;
end;
$$;

notify pgrst, 'reload schema';
