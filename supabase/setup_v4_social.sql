-- 언리미티드 핏 v4: 1:1 메시지 · 알림 · 코치 요금제 · (테스트) 결제 · 커뮤니티 통계
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- ═════════════════════════════════════════════
-- 1) 코치 요금제
-- ═════════════════════════════════════════════
create table if not exists public.coach_plans (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title text not null,
  price int not null default 0 check (price >= 0),          -- 원
  period_days int not null default 30 check (period_days between 1 and 366),
  description text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

alter table public.coach_plans enable row level security;

drop policy if exists "plans: read" on public.coach_plans;
create policy "plans: read" on public.coach_plans
  for select to authenticated
  using (active or coach_id = (select auth.uid()));

drop policy if exists "plans: coach write" on public.coach_plans;
create policy "plans: coach write" on public.coach_plans
  for all to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid()));

create index if not exists idx_plans_coach on public.coach_plans (coach_id);

-- 코칭 관계에 요금제·가격·이용 기간
alter table public.coaching_links add column if not exists plan_id uuid references public.coach_plans (id) on delete set null;
alter table public.coaching_links add column if not exists price int;
alter table public.coaching_links add column if not exists paid_until date;

-- 요금제를 고르면 가격을 그 시점 가격으로 고정 (애슬릿이 가격을 바꿀 수 없게)
create or replace function public.coaching_link_plan()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_coach uuid;
  v_price int;
begin
  if tg_op = 'INSERT' or new.plan_id is distinct from old.plan_id then
    if new.plan_id is null then
      new.price := null;
    else
      select coach_id, price into v_coach, v_price
      from public.coach_plans where id = new.plan_id and active;
      if v_coach is null or v_coach <> new.coach_id then
        raise exception '이 코치의 요금제가 아니에요.';
      end if;
      new.price := v_price;
    end if;
  elsif new.price is distinct from old.price then
    new.price := old.price;  -- 가격 직접 수정 금지
  end if;

  -- 이용 기간은 결제 함수(pay_coaching_test)에서만 바꿀 수 있음
  if tg_op = 'UPDATE'
     and new.paid_until is distinct from old.paid_until
     and coalesce(current_setting('uf.allow_pay', true), '') <> 'on' then
    new.paid_until := old.paid_until;
  end if;
  if tg_op = 'INSERT' and coalesce(current_setting('uf.allow_pay', true), '') <> 'on' then
    new.paid_until := null;
  end if;
  return new;
end;
$$;

drop trigger if exists coaching_link_plan on public.coaching_links;
create trigger coaching_link_plan
  before insert or update on public.coaching_links
  for each row execute procedure public.coaching_link_plan();

-- ═════════════════════════════════════════════
-- 2) 결제 기록 (지금은 테스트 결제. 나중에 PG사 검증으로 교체)
-- ═════════════════════════════════════════════
create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  link_id uuid not null references public.coaching_links (id) on delete cascade,
  athlete_id uuid not null references public.profiles (id) on delete cascade,
  coach_id uuid not null references public.profiles (id) on delete cascade,
  plan_id uuid references public.coach_plans (id) on delete set null,
  amount int not null,
  method text not null default 'test',
  status text not null default 'paid' check (status in ('paid', 'refunded')),
  period_start date not null,
  period_end date not null,
  created_at timestamptz not null default now()
);

alter table public.payments enable row level security;

drop policy if exists "payments: read own" on public.payments;
create policy "payments: read own" on public.payments
  for select to authenticated
  using ((select auth.uid()) in (athlete_id, coach_id));
-- 추가·수정은 결제 함수로만 (직접 insert 정책 없음)

-- 테스트 결제: 애슬릿이 '코칭 중' 관계의 요금제를 결제 → 이용 기간 연장
create or replace function public.pay_coaching_test(p_link uuid)
returns date
language plpgsql security definer
set search_path = ''
as $$
declare
  v_link public.coaching_links%rowtype;
  v_period int;
  v_start date;
  v_end date;
begin
  select * into v_link from public.coaching_links where id = p_link;
  if v_link.id is null or v_link.athlete_id is distinct from (select auth.uid()) then
    raise exception '내 코칭 신청이 아니에요.';
  end if;
  if v_link.status <> 'active' then
    raise exception '코치가 수락한 뒤에 결제할 수 있어요.';
  end if;
  if v_link.plan_id is null then
    raise exception '요금제가 선택되지 않았어요.';
  end if;
  select period_days into v_period from public.coach_plans where id = v_link.plan_id;
  if v_period is null then
    raise exception '요금제를 찾을 수 없어요.';
  end if;

  v_start := greatest(current_date, coalesce(v_link.paid_until + 1, current_date));
  v_end := v_start + (v_period - 1);

  insert into public.payments (link_id, athlete_id, coach_id, plan_id, amount, method, period_start, period_end)
  values (v_link.id, v_link.athlete_id, v_link.coach_id, v_link.plan_id, coalesce(v_link.price, 0), 'test', v_start, v_end);

  perform set_config('uf.allow_pay', 'on', true);
  update public.coaching_links set paid_until = v_end where id = v_link.id;
  perform set_config('uf.allow_pay', 'off', true);
  return v_end;
end;
$$;

-- ═════════════════════════════════════════════
-- 3) 알림
-- ═════════════════════════════════════════════
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null,          -- request / accepted / rejected / ended / video / feedback / program / payment
  mode text not null default 'athlete' check (mode in ('coach', 'athlete')), -- 어느 모드에서 볼 알림인지
  title text not null,
  body text,
  link_type text,              -- coaching / video / program / payment
  link_id uuid,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.notifications enable row level security;

drop policy if exists "notifications: read own" on public.notifications;
create policy "notifications: read own" on public.notifications
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "notifications: mark read own" on public.notifications;
create policy "notifications: mark read own" on public.notifications
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "notifications: delete own" on public.notifications;
create policy "notifications: delete own" on public.notifications
  for delete to authenticated
  using (user_id = (select auth.uid()));

create index if not exists idx_notifications_user on public.notifications (user_id, created_at desc);

-- 내부용 알림 만들기 (앱에서 직접 부를 수 없음)
create or replace function public.notify(
  p_user uuid, p_kind text, p_mode text, p_title text, p_body text,
  p_link_type text, p_link_id uuid)
returns void
language sql security definer
set search_path = ''
as $$
  insert into public.notifications (user_id, kind, mode, title, body, link_type, link_id)
  select p_user, p_kind, p_mode, p_title, p_body, p_link_type, p_link_id
  where p_user is not null;
$$;
revoke execute on function public.notify(uuid, text, text, text, text, text, uuid) from public, anon, authenticated;

create or replace function public.profile_name(p_id uuid)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select name from public.profiles where id = p_id), '');
$$;

-- 코칭 신청 / 상태 변경 알림
create or replace function public.on_coaching_link_change()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform public.notify(new.coach_id, 'request', 'coach', '새 코칭 신청',
      public.profile_name(new.athlete_id) || '님이 코칭을 신청했어요.', 'coaching', new.id);
  elsif new.status is distinct from old.status then
    if new.status = 'pending' then
      perform public.notify(new.coach_id, 'request', 'coach', '새 코칭 신청',
        public.profile_name(new.athlete_id) || '님이 다시 코칭을 신청했어요.', 'coaching', new.id);
    elsif new.status = 'active' then
      perform public.notify(new.athlete_id, 'accepted', 'athlete', '코칭이 시작됐어요',
        public.profile_name(new.coach_id) || ' 코치가 신청을 수락했어요.'
        || case when coalesce(new.price, 0) > 0 then ' 결제를 진행해 주세요.' else '' end,
        'coaching', new.id);
    elsif new.status = 'rejected' then
      perform public.notify(new.athlete_id, 'rejected', 'athlete', '코칭 신청이 거절됐어요',
        public.profile_name(new.coach_id) || ' 코치가 신청을 거절했어요.', 'coaching', new.id);
    elsif new.status = 'ended' then
      if (select auth.uid()) = new.coach_id then
        perform public.notify(new.athlete_id, 'ended', 'athlete', '코칭이 종료됐어요',
          public.profile_name(new.coach_id) || ' 코치와의 코칭이 종료됐어요.', 'coaching', new.id);
      else
        perform public.notify(new.coach_id, 'ended', 'coach',
          case when old.status = 'pending' then '코칭 신청이 취소됐어요' else '코칭이 종료됐어요' end,
          public.profile_name(new.athlete_id) || '님'
          || case when old.status = 'pending' then '이 신청을 취소했어요.' else '과의 코칭이 종료됐어요.' end,
          'coaching', new.id);
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists coaching_link_notify on public.coaching_links;
create trigger coaching_link_notify
  after insert or update on public.coaching_links
  for each row execute procedure public.on_coaching_link_change();

-- 영상 / 피드백 알림
create or replace function public.on_video_insert()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_ex text;
begin
  select name into v_ex from public.program_exercises where id = new.exercise_id;
  if new.kind = 'workout' then
    perform public.notify(new.coach_id, 'video', 'coach', '새 운동 영상',
      public.profile_name(new.athlete_id) || '님 · ' || coalesce(v_ex, '운동')
      || coalesce(' ' || new.set_no || '세트', ''), 'video', new.id);
  else
    perform public.notify(new.athlete_id, 'feedback', 'athlete', '새 피드백',
      public.profile_name(new.coach_id) || ' 코치 · ' || coalesce(v_ex, '운동')
      || coalesce(' · ' || left(new.note, 40), ''), 'video', new.parent_id);
  end if;
  return new;
end;
$$;

drop trigger if exists workout_videos_notify on public.workout_videos;
create trigger workout_videos_notify
  after insert on public.workout_videos
  for each row execute procedure public.on_video_insert();

-- 새 프로그램 알림
create or replace function public.on_program_insert()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform public.notify(new.athlete_id, 'program', 'athlete', '새 프로그램',
    public.profile_name(new.coach_id) || ' 코치가 "' || new.title || '" 프로그램을 보냈어요.',
    'program', new.id);
  return new;
end;
$$;

drop trigger if exists programs_notify on public.programs;
create trigger programs_notify
  after insert on public.programs
  for each row execute procedure public.on_program_insert();

-- 결제 알림
create or replace function public.on_payment_insert()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform public.notify(new.coach_id, 'payment', 'coach', '결제 완료',
    public.profile_name(new.athlete_id) || '님이 ' || to_char(new.amount, 'FM999,999,999')
    || '원을 결제했어요. (' || to_char(new.period_start, 'MM/DD') || '~' || to_char(new.period_end, 'MM/DD') || ')',
    'coaching', new.link_id);
  return new;
end;
$$;

drop trigger if exists payments_notify on public.payments;
create trigger payments_notify
  after insert on public.payments
  for each row execute procedure public.on_payment_insert();

-- ═════════════════════════════════════════════
-- 4) 1:1 메시지
-- ═════════════════════════════════════════════
create table if not exists public.chat_rooms (
  id uuid primary key default gen_random_uuid(),
  user_a uuid not null references public.profiles (id) on delete cascade,
  user_b uuid not null references public.profiles (id) on delete cascade,
  last_message text,
  last_message_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_a, user_b),
  check (user_a < user_b)
);

alter table public.chat_rooms enable row level security;

drop policy if exists "rooms: members read" on public.chat_rooms;
create policy "rooms: members read" on public.chat_rooms
  for select to authenticated
  using ((select auth.uid()) in (user_a, user_b));
-- 방 만들기는 get_or_create_room 함수로만

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.chat_rooms (id) on delete cascade,
  sender_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  body text not null check (length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);

create table if not exists public.chat_reads (
  room_id uuid not null references public.chat_rooms (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  last_read_at timestamptz not null default now(),
  primary key (room_id, user_id)
);

create or replace function public.is_room_member(p_room uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.chat_rooms
    where id = p_room and (select auth.uid()) in (user_a, user_b)
  );
$$;

alter table public.messages enable row level security;

drop policy if exists "messages: members read" on public.messages;
create policy "messages: members read" on public.messages
  for select to authenticated
  using (public.is_room_member(room_id));

drop policy if exists "messages: members send" on public.messages;
create policy "messages: members send" on public.messages
  for insert to authenticated
  with check (sender_id = (select auth.uid()) and public.is_room_member(room_id));

alter table public.chat_reads enable row level security;

drop policy if exists "reads: own" on public.chat_reads;
create policy "reads: own" on public.chat_reads
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and public.is_room_member(room_id));

create index if not exists idx_messages_room on public.messages (room_id, created_at);

-- 메시지가 오면 대화방 마지막 메시지 갱신
create or replace function public.on_message_insert()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  update public.chat_rooms
     set last_message = left(new.body, 100), last_message_at = new.created_at
   where id = new.room_id;
  return new;
end;
$$;

drop trigger if exists messages_after_insert on public.messages;
create trigger messages_after_insert
  after insert on public.messages
  for each row execute procedure public.on_message_insert();

-- 대화 가능한 상대: 코칭 관계(신청 포함)가 있거나, 상대가 코치로 활동 중
create or replace function public.can_chat_with(p_other uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_other is distinct from (select auth.uid())
    and (
      exists (
        select 1 from public.coaching_links
        where (coach_id = (select auth.uid()) and athlete_id = p_other)
           or (athlete_id = (select auth.uid()) and coach_id = p_other)
      )
      or exists (select 1 from public.profiles where id = p_other and coach_enabled)
    );
$$;

-- 대화방 열기 (없으면 만들기)
create or replace function public.get_or_create_room(p_other uuid)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_a uuid;
  v_b uuid;
  v_id uuid;
begin
  if v_me is null then
    raise exception '로그인이 필요해요.';
  end if;
  v_a := least(v_me, p_other);
  v_b := greatest(v_me, p_other);
  select id into v_id from public.chat_rooms where user_a = v_a and user_b = v_b;
  if v_id is not null then
    return v_id;
  end if;
  if not public.can_chat_with(p_other) then
    raise exception '코칭 관계가 있거나 코치로 활동 중인 사람에게만 메시지를 보낼 수 있어요.';
  end if;
  insert into public.chat_rooms (user_a, user_b) values (v_a, v_b)
  on conflict (user_a, user_b) do nothing
  returning id into v_id;
  if v_id is null then
    select id into v_id from public.chat_rooms where user_a = v_a and user_b = v_b;
  end if;
  return v_id;
end;
$$;

-- 내 대화방 목록 (상대 이름 · 마지막 메시지 · 안 읽은 수)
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
             and m.created_at > coalesce(
               (select last_read_at from public.chat_reads cr
                 where cr.room_id = r.id and cr.user_id = (select auth.uid())),
               '-infinity'::timestamptz))
  from public.chat_rooms r
  join public.profiles o
    on o.id = case when r.user_a = (select auth.uid()) then r.user_b else r.user_a end
  where (select auth.uid()) in (r.user_a, r.user_b)
  order by coalesce(r.last_message_at, r.created_at) desc;
$$;

-- 대화방 읽음 표시 (서버 시각 기준)
create or replace function public.mark_room_read(p_room uuid)
returns void
language plpgsql security invoker
set search_path = ''
as $$
begin
  insert into public.chat_reads (room_id, user_id, last_read_at)
  values (p_room, (select auth.uid()), now())
  on conflict (room_id, user_id) do update set last_read_at = excluded.last_read_at;
end;
$$;

-- 배지용: 안 읽은 알림 수(모드별) + 안 읽은 메시지 수
create or replace function public.my_badges()
returns table (coach_notifications int, athlete_notifications int, unread_messages int)
language sql stable security definer
set search_path = ''
as $$
  select
    (select count(*)::int from public.notifications
      where user_id = (select auth.uid()) and read_at is null and mode = 'coach'),
    (select count(*)::int from public.notifications
      where user_id = (select auth.uid()) and read_at is null and mode = 'athlete'),
    (select coalesce(sum(unread), 0)::int from public.my_chat_rooms());
$$;

-- ═════════════════════════════════════════════
-- 5) 커뮤니티: 코치별 코칭 중인 인원 (이름은 공개 설정한 사람만 따로 조회)
-- ═════════════════════════════════════════════
create or replace function public.coach_stats()
returns table (coach_id uuid, active_count int, public_count int)
language sql stable security definer
set search_path = ''
as $$
  select p.id,
         (select count(*)::int from public.coaching_links l where l.coach_id = p.id and l.status = 'active'),
         (select count(*)::int from public.coaching_links l where l.coach_id = p.id and l.status = 'active' and l.is_public)
  from public.profiles p
  where p.coach_enabled;
$$;

-- ═════════════════════════════════════════════
-- 6) 실시간(메시지·알림) 켜기
-- ═════════════════════════════════════════════
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
      execute 'alter publication supabase_realtime add table public.messages';
    end if;
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'notifications') then
      execute 'alter publication supabase_realtime add table public.notifications';
    end if;
  end if;
end;
$$;

notify pgrst, 'reload schema';
