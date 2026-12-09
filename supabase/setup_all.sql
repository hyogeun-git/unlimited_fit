-- 언리미티드 핏 전체 DB 설정 (한 번에 실행용)
-- 여러 번 실행해도 안전해요. 이미 있는 건 건너뛰고 빠진 것만 만들어요.

-- 언리미티드 핏: 사용자 프로필 테이블
-- Supabase 대시보드 → SQL Editor → 이 내용 전체를 붙여 넣고 Run

-- 1) 프로필 테이블
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  name text not null,
  last_mode text not null default 'athlete'
    check (last_mode in ('coach', 'athlete')),
  created_at timestamptz not null default now()
);

-- 2) 보안 규칙 (RLS)
alter table public.profiles enable row level security;

-- 로그인한 사용자는 프로필 목록을 볼 수 있음 (커뮤니티 코치 리스트용)
drop policy if exists "profiles are viewable by signed-in users" on public.profiles;
create policy "profiles are viewable by signed-in users"
  on public.profiles for select
  to authenticated
  using (true);

-- 자기 프로필만 수정 가능
drop policy if exists "users can update own profile" on public.profiles;
create policy "users can update own profile"
  on public.profiles for update
  to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- 3) 회원가입하면 자동으로 프로필 생성
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'name', split_part(new.email, '@', 1))
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- 언리미티드 핏 v2: 코치-애슬릿 연결 + 운동 프로그램 + 운동 기록
-- Supabase 대시보드 → SQL Editor → 새 쿼리(+)에 전체 붙여 넣고 Run
-- (setup.sql을 먼저 실행한 상태여야 해요. 여러 번 실행해도 괜찮아요)

-- ─────────────────────────────────────────────
-- 0) 프로필에 코치 정보 추가
-- ─────────────────────────────────────────────
alter table public.profiles add column if not exists coach_enabled boolean not null default false;
alter table public.profiles add column if not exists coach_bio text;

-- ─────────────────────────────────────────────
-- 1) 코칭 관계 (신청 → 수락)
-- ─────────────────────────────────────────────
create table if not exists public.coaching_links (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null references public.profiles (id) on delete cascade,
  athlete_id uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'active', 'rejected', 'ended')),
  message text,
  is_public boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (coach_id, athlete_id),
  check (coach_id <> athlete_id)
);

alter table public.coaching_links enable row level security;

drop policy if exists "links: read own or public" on public.coaching_links;
create policy "links: read own or public" on public.coaching_links
  for select to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id) or (is_public and status = 'active'));

drop policy if exists "links: athlete requests" on public.coaching_links;
create policy "links: athlete requests" on public.coaching_links
  for insert to authenticated
  with check (athlete_id = (select auth.uid()) and status = 'pending');

drop policy if exists "links: both sides update" on public.coaching_links;
create policy "links: both sides update" on public.coaching_links
  for update to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id))
  with check ((select auth.uid()) in (coach_id, athlete_id));

drop policy if exists "links: both sides delete" on public.coaching_links;
create policy "links: both sides delete" on public.coaching_links
  for delete to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id));

-- 애슬릿은 스스로 '수락(active)' 상태로 바꿀 수 없게 막기
create or replace function public.guard_coaching_link_status()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status is distinct from old.status
     and (select auth.uid()) is distinct from old.coach_id
     and new.status not in ('pending', 'ended') then
    raise exception '코치만 신청을 수락하거나 거절할 수 있어요.';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists coaching_link_guard on public.coaching_links;
create trigger coaching_link_guard
  before update on public.coaching_links
  for each row execute procedure public.guard_coaching_link_status();

-- 현재 사용자가 이 애슬릿의 '수락된' 코치인지
create or replace function public.is_active_coach_of(p_athlete uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.coaching_links
    where coach_id = (select auth.uid())
      and athlete_id = p_athlete
      and status = 'active'
  );
$$;

-- ─────────────────────────────────────────────
-- 2) 프로그램 → 일차 → 종목
-- ─────────────────────────────────────────────
create table if not exists public.programs (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  athlete_id uuid not null references public.profiles (id) on delete cascade,
  title text not null,
  start_date date not null default current_date,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.program_days (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.programs (id) on delete cascade,
  week int not null check (week >= 1),
  day int not null check (day between 1 and 7),
  title text,
  unique (program_id, week, day)
);

create table if not exists public.program_exercises (
  id uuid primary key default gen_random_uuid(),
  day_id uuid not null references public.program_days (id) on delete cascade,
  sort int not null default 0,
  name text not null,
  sets int,
  reps text,            -- "5", "8-10" 처럼 범위도 가능
  weight_kg numeric,
  percent_1rm numeric,  -- 1RM 대비 %
  rpe numeric,          -- 체감 강도
  rest_sec int,         -- 휴식 시간(초)
  memo text
);

-- 운동 요일 (1=월 … 7=일). 예) {1,3,5} = 월·수·금, 주 3일
alter table public.programs
  add column if not exists training_days int[] not null default '{1,2,3,4,5,6,7}';
alter table public.programs drop constraint if exists programs_training_days_check;
alter table public.programs add constraint programs_training_days_check
  check (training_days <@ array[1,2,3,4,5,6,7] and cardinality(training_days) between 1 and 7);

-- 운동 기록 (애슬릿이 세트 완료 체크)
create table if not exists public.workout_logs (
  id uuid primary key default gen_random_uuid(),
  exercise_id uuid not null references public.program_exercises (id) on delete cascade,
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  set_no int not null,
  done boolean not null default true,
  actual_weight numeric,
  actual_reps int,
  updated_at timestamptz not null default now(),
  unique (exercise_id, set_no)
);

-- 권한 확인용 함수들
create or replace function public.can_read_program(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs
    where id = p_program and (select auth.uid()) in (coach_id, athlete_id)
  );
$$;

create or replace function public.can_edit_program(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs
    where id = p_program and coach_id = (select auth.uid())
  );
$$;

-- 현재 사용자가 이 프로그램을 받은 애슬릿인지
create or replace function public.is_program_athlete(p_program uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.programs
    where id = p_program and athlete_id = (select auth.uid())
  );
$$;

create or replace function public.program_of_day(p_day uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select program_id from public.program_days where id = p_day;
$$;

create or replace function public.program_of_exercise(p_ex uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select d.program_id
  from public.program_exercises e
  join public.program_days d on d.id = e.day_id
  where e.id = p_ex;
$$;

-- programs 보안 규칙
alter table public.programs enable row level security;

drop policy if exists "programs: read" on public.programs;
create policy "programs: read" on public.programs
  for select to authenticated
  using ((select auth.uid()) in (coach_id, athlete_id));

drop policy if exists "programs: coach insert" on public.programs;
create policy "programs: coach insert" on public.programs
  for insert to authenticated
  with check (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id));

drop policy if exists "programs: coach update" on public.programs;
create policy "programs: coach update" on public.programs
  for update to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid()));

drop policy if exists "programs: coach delete" on public.programs;
create policy "programs: coach delete" on public.programs
  for delete to authenticated
  using (coach_id = (select auth.uid()));

-- program_days 보안 규칙
alter table public.program_days enable row level security;

drop policy if exists "days: read" on public.program_days;
create policy "days: read" on public.program_days
  for select to authenticated
  using (public.can_read_program(program_id));

drop policy if exists "days: coach write" on public.program_days;
create policy "days: coach write" on public.program_days
  for all to authenticated
  using (public.can_edit_program(program_id))
  with check (public.can_edit_program(program_id));

-- program_exercises 보안 규칙
alter table public.program_exercises enable row level security;

drop policy if exists "exercises: read" on public.program_exercises;
create policy "exercises: read" on public.program_exercises
  for select to authenticated
  using (public.can_read_program(public.program_of_day(day_id)));

drop policy if exists "exercises: coach write" on public.program_exercises;
create policy "exercises: coach write" on public.program_exercises
  for all to authenticated
  using (public.can_edit_program(public.program_of_day(day_id)))
  with check (public.can_edit_program(public.program_of_day(day_id)));

-- workout_logs 보안 규칙
alter table public.workout_logs enable row level security;

drop policy if exists "logs: read" on public.workout_logs;
create policy "logs: read" on public.workout_logs
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_edit_program(public.program_of_exercise(exercise_id))
  );

drop policy if exists "logs: athlete write" on public.workout_logs;
create policy "logs: athlete write" on public.workout_logs
  for all to authenticated
  using (athlete_id = (select auth.uid()))
  with check (
    athlete_id = (select auth.uid())
    and public.is_program_athlete(public.program_of_exercise(exercise_id))
  );

-- 조회 속도용 인덱스
create index if not exists idx_links_coach on public.coaching_links (coach_id);
create index if not exists idx_links_athlete on public.coaching_links (athlete_id);
create index if not exists idx_programs_coach on public.programs (coach_id);
create index if not exists idx_programs_athlete on public.programs (athlete_id);
create index if not exists idx_days_program on public.program_days (program_id);
create index if not exists idx_ex_day on public.program_exercises (day_id);
create index if not exists idx_logs_ex on public.workout_logs (exercise_id);

notify pgrst, 'reload schema';

-- 언리미티드 핏 v3: 애슬릿 실제 운동 기록 · 메모 · 운동/피드백 영상
-- Supabase 대시보드 → SQL Editor → 새 쿼리(+)에 전체 붙여 넣고 Run
-- (setup.sql, setup_v2_coaching_program.sql 을 먼저 실행한 상태여야 해요. 여러 번 실행해도 괜찮아요)

-- ─────────────────────────────────────────────
-- 1) 세트별 실제 기록: 무게·횟수(이미 있음) + RPE·메모
-- ─────────────────────────────────────────────
alter table public.workout_logs add column if not exists actual_rpe numeric;
alter table public.workout_logs add column if not exists note text;

-- ─────────────────────────────────────────────
-- 2) 종목별 애슬릿 메모 (종목을 바꿔서 했으면 actual_name)
-- ─────────────────────────────────────────────
create table if not exists public.exercise_notes (
  exercise_id uuid primary key references public.program_exercises (id) on delete cascade,
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  actual_name text,
  note text,
  updated_at timestamptz not null default now()
);

alter table public.exercise_notes enable row level security;

drop policy if exists "ex notes: read" on public.exercise_notes;
create policy "ex notes: read" on public.exercise_notes
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_edit_program(public.program_of_exercise(exercise_id))
  );

drop policy if exists "ex notes: athlete write" on public.exercise_notes;
create policy "ex notes: athlete write" on public.exercise_notes
  for all to authenticated
  using (athlete_id = (select auth.uid()))
  with check (
    athlete_id = (select auth.uid())
    and public.is_program_athlete(public.program_of_exercise(exercise_id))
  );

-- ─────────────────────────────────────────────
-- 3) 그날 운동 메모 + 전체 체감 강도
-- ─────────────────────────────────────────────
create table if not exists public.day_notes (
  day_id uuid primary key references public.program_days (id) on delete cascade,
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  note text,
  session_rpe numeric,
  updated_at timestamptz not null default now()
);

alter table public.day_notes enable row level security;

drop policy if exists "day notes: read" on public.day_notes;
create policy "day notes: read" on public.day_notes
  for select to authenticated
  using (
    athlete_id = (select auth.uid())
    or public.can_edit_program(public.program_of_day(day_id))
  );

drop policy if exists "day notes: athlete write" on public.day_notes;
create policy "day notes: athlete write" on public.day_notes
  for all to authenticated
  using (athlete_id = (select auth.uid()))
  with check (
    athlete_id = (select auth.uid())
    and public.is_program_athlete(public.program_of_day(day_id))
  );

-- ─────────────────────────────────────────────
-- 4) 영상: 애슬릿 운동 영상(workout) / 코치 피드백(feedback)
-- ─────────────────────────────────────────────
create table if not exists public.workout_videos (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.programs (id) on delete cascade,
  exercise_id uuid references public.program_exercises (id) on delete cascade,
  athlete_id uuid references public.profiles (id) on delete cascade,  -- 자동 채움
  coach_id uuid references public.profiles (id) on delete cascade,    -- 자동 채움
  uploader_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  kind text not null default 'workout' check (kind in ('workout', 'feedback')),
  parent_id uuid references public.workout_videos (id) on delete cascade, -- 피드백이 달린 원본 영상
  storage_path text,       -- 영상 파일 위치 (텍스트만 있는 피드백이면 null)
  note text,               -- 애슬릿 메모 / 코치 피드백 글
  coach_seen_at timestamptz,
  created_at timestamptz not null default now(),
  check (storage_path is not null or note is not null)
);

-- 애슬릿·코치는 프로그램에서 자동으로 채움 (다른 사람인 척 못 하게)
create or replace function public.fill_video_people()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  select p.athlete_id, p.coach_id
    into new.athlete_id, new.coach_id
  from public.programs p
  where p.id = new.program_id;
  return new;
end;
$$;

drop trigger if exists workout_videos_fill on public.workout_videos;
create trigger workout_videos_fill
  before insert on public.workout_videos
  for each row execute procedure public.fill_video_people();

alter table public.workout_videos enable row level security;

drop policy if exists "videos: read" on public.workout_videos;
create policy "videos: read" on public.workout_videos
  for select to authenticated
  using ((select auth.uid()) in (athlete_id, coach_id));

drop policy if exists "videos: insert" on public.workout_videos;
create policy "videos: insert" on public.workout_videos
  for insert to authenticated
  with check (
    uploader_id = (select auth.uid())
    and (
      (kind = 'workout' and uploader_id = athlete_id and parent_id is null)
      or (kind = 'feedback' and uploader_id = coach_id and parent_id is not null)
    )
  );

drop policy if exists "videos: update" on public.workout_videos;
create policy "videos: update" on public.workout_videos
  for update to authenticated
  using ((select auth.uid()) in (athlete_id, coach_id))
  with check ((select auth.uid()) in (athlete_id, coach_id));

drop policy if exists "videos: delete own" on public.workout_videos;
create policy "videos: delete own" on public.workout_videos
  for delete to authenticated
  using (uploader_id = (select auth.uid()));

-- 몇 세트 영상인지 (선택) / 애슬릿이 피드백을 확인한 시각
alter table public.workout_videos add column if not exists set_no int;
alter table public.workout_videos drop constraint if exists workout_videos_set_no_check;
alter table public.workout_videos add constraint workout_videos_set_no_check
  check (set_no is null or set_no between 1 and 100);
alter table public.workout_videos add column if not exists athlete_seen_at timestamptz;

create index if not exists idx_videos_coach on public.workout_videos (coach_id, created_at desc);
create index if not exists idx_videos_exercise on public.workout_videos (exercise_id);
create index if not exists idx_videos_parent on public.workout_videos (parent_id);

-- ─────────────────────────────────────────────
-- 5) 영상 파일 저장소 (비공개)
--    파일 경로: {올린 사람 id}/{파일명}
--    무료 플랜은 파일 1개당 최대 50MB
-- ─────────────────────────────────────────────
insert into storage.buckets (id, name, public, file_size_limit)
values ('workout-videos', 'workout-videos', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = 52428800;

-- 본인 폴더에만 업로드
drop policy if exists "videos bucket: upload own folder" on storage.objects;
create policy "videos bucket: upload own folder" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'workout-videos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- 본인이 올린 파일 + 나와 관련된 영상(애슬릿·코치)만 볼 수 있음
drop policy if exists "videos bucket: read related" on storage.objects;
create policy "videos bucket: read related" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'workout-videos'
    and (
      (storage.foldername(name))[1] = (select auth.uid())::text
      or exists (
        select 1 from public.workout_videos v
        where v.storage_path = name
          and (select auth.uid()) in (v.athlete_id, v.coach_id)
      )
    )
  );

-- 본인이 올린 파일만 삭제
drop policy if exists "videos bucket: delete own" on storage.objects;
create policy "videos bucket: delete own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'workout-videos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

notify pgrst, 'reload schema';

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

-- 언리미티드 핏 v5: 프로그램 숨기기 (코치·애슬릿 각자 따로)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

create table if not exists public.program_hidden (
  program_id uuid not null references public.programs (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  hidden_at timestamptz not null default now(),
  primary key (program_id, user_id)
);

alter table public.program_hidden enable row level security;

drop policy if exists "hidden: own" on public.program_hidden;
create policy "hidden: own" on public.program_hidden
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and public.can_read_program(program_id));

notify pgrst, 'reload schema';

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

-- 언리미티드 핏 v8: 베타 의견 보내기
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.
-- 모인 의견은 Supabase → Table Editor → beta_feedback 에서 볼 수 있어요.

create table if not exists public.beta_feedback (
  id uuid primary key default gen_random_uuid(),
  user_id uuid default auth.uid() references public.profiles (id) on delete set null,
  kind text not null default 'idea' check (kind in ('bug', 'idea', 'etc')),
  mode text,                -- 보낼 때 모드 (coach / athlete)
  message text not null check (length(trim(message)) between 1 and 3000),
  app_version text,
  platform text,            -- windows / android / ios / web
  created_at timestamptz not null default now()
);

alter table public.beta_feedback enable row level security;

drop policy if exists "feedback: send" on public.beta_feedback;
create policy "feedback: send" on public.beta_feedback
  for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists "feedback: read own" on public.beta_feedback;
create policy "feedback: read own" on public.beta_feedback
  for select to authenticated
  using (user_id = (select auth.uid()));

notify pgrst, 'reload schema';


-- 언리미티드 핏 v9: 애슬릿 신체 정보 · 운동 퍼포먼스 · 데일리 체크인 · 코치 식단 목표
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 코치가 이 애슬릿의 데이터를 볼 수 있는지 (코칭 중이거나 종료 후 30일 이내)
create or replace function public.can_coach_view_athlete(p_athlete uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.coaching_links l
    where l.coach_id = (select auth.uid()) and l.athlete_id = p_athlete
      and (l.status = 'active' or (l.status = 'ended' and l.ended_at > now() - interval '30 days'))
  );
$$;

-- ─────────────────────────────────────────────
-- 1) 신체 정보 (애슬릿 1명당 1줄)
-- ─────────────────────────────────────────────
create table if not exists public.athlete_body (
  user_id uuid primary key default auth.uid() references public.profiles (id) on delete cascade,
  height_cm numeric(4,1) check (height_cm between 50 and 260),
  weight_kg numeric(4,1) check (weight_kg between 20 and 400),
  sex text check (sex in ('M', 'F')),
  experience_months int check (experience_months between 0 and 1200),
  goal text check (length(goal) <= 200),
  updated_at timestamptz not null default now()
);

alter table public.athlete_body enable row level security;

drop policy if exists "body: read" on public.athlete_body;
create policy "body: read" on public.athlete_body
  for select to authenticated
  using (user_id = (select auth.uid()) or public.can_coach_view_athlete(user_id));

drop policy if exists "body: insert own" on public.athlete_body;
create policy "body: insert own" on public.athlete_body
  for insert to authenticated with check (user_id = (select auth.uid()));

drop policy if exists "body: update own" on public.athlete_body;
create policy "body: update own" on public.athlete_body
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

drop policy if exists "body: delete own" on public.athlete_body;
create policy "body: delete own" on public.athlete_body
  for delete to authenticated using (user_id = (select auth.uid()));

-- ─────────────────────────────────────────────
-- 2) 운동 퍼포먼스 기록 (1RM, 이력으로 쌓임 → 나중에 그래프)
--    lift_key: squat / bench / deadlift / ohp / pullup / dip / custom
--    중량 풀업·딥스는 '추가 무게' 기준
-- ─────────────────────────────────────────────
create table if not exists public.performance_records (
  id uuid primary key default gen_random_uuid(),
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  lift_key text not null check (lift_key in ('squat', 'bench', 'deadlift', 'ohp', 'pullup', 'dip', 'custom')),
  lift_name text not null check (length(trim(lift_name)) between 1 and 40),
  value_kg numeric(5,1) not null check (value_kg between 0 and 1000),
  source text not null default 'manual' check (source in ('manual', 'auto')),
  recorded_on date not null default current_date,
  created_at timestamptz not null default now()
);

create index if not exists idx_perf_athlete on public.performance_records (athlete_id, lift_key, recorded_on desc);

alter table public.performance_records enable row level security;

drop policy if exists "perf: read" on public.performance_records;
create policy "perf: read" on public.performance_records
  for select to authenticated
  using (athlete_id = (select auth.uid()) or public.can_coach_view_athlete(athlete_id));

drop policy if exists "perf: insert own" on public.performance_records;
create policy "perf: insert own" on public.performance_records
  for insert to authenticated with check (athlete_id = (select auth.uid()));

drop policy if exists "perf: update own" on public.performance_records;
create policy "perf: update own" on public.performance_records
  for update to authenticated
  using (athlete_id = (select auth.uid())) with check (athlete_id = (select auth.uid()));

drop policy if exists "perf: delete own" on public.performance_records;
create policy "perf: delete own" on public.performance_records
  for delete to authenticated using (athlete_id = (select auth.uid()));

-- ─────────────────────────────────────────────
-- 3) 데일리 체크인 (하루 1줄)
-- ─────────────────────────────────────────────
create table if not exists public.daily_checkins (
  id uuid primary key default gen_random_uuid(),
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  day date not null,
  weight_kg numeric(4,1) check (weight_kg between 20 and 400),
  sleep_hours numeric(3,1) check (sleep_hours between 0 and 24),
  condition smallint check (condition between 1 and 5),
  soreness smallint check (soreness between 1 and 5),
  carbs_g int check (carbs_g between 0 and 3000),
  protein_g int check (protein_g between 0 and 1000),
  fat_g int check (fat_g between 0 and 1000),
  kcal int check (kcal between 0 and 20000),
  memo text check (length(memo) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (athlete_id, day)
);

create index if not exists idx_checkins_athlete on public.daily_checkins (athlete_id, day desc);

alter table public.daily_checkins enable row level security;

drop policy if exists "checkin: read" on public.daily_checkins;
create policy "checkin: read" on public.daily_checkins
  for select to authenticated
  using (athlete_id = (select auth.uid()) or public.can_coach_view_athlete(athlete_id));

drop policy if exists "checkin: insert own" on public.daily_checkins;
create policy "checkin: insert own" on public.daily_checkins
  for insert to authenticated with check (athlete_id = (select auth.uid()));

drop policy if exists "checkin: update own" on public.daily_checkins;
create policy "checkin: update own" on public.daily_checkins
  for update to authenticated
  using (athlete_id = (select auth.uid())) with check (athlete_id = (select auth.uid()));

drop policy if exists "checkin: delete own" on public.daily_checkins;
create policy "checkin: delete own" on public.daily_checkins
  for delete to authenticated using (athlete_id = (select auth.uid()));

-- 가장 최근 날짜의 체크인 체중을 신체 정보 체중에도 반영
create or replace function public.sync_body_weight()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.weight_kg is not null and not exists (
    select 1 from public.daily_checkins
    where athlete_id = new.athlete_id and day > new.day and weight_kg is not null
  ) then
    insert into public.athlete_body (user_id, weight_kg, updated_at)
    values (new.athlete_id, new.weight_kg, now())
    on conflict (user_id) do update set weight_kg = excluded.weight_kg, updated_at = now();
  end if;
  return new;
end;
$$;

drop trigger if exists checkin_sync_weight on public.daily_checkins;
create trigger checkin_sync_weight
  after insert or update of weight_kg, day on public.daily_checkins
  for each row execute procedure public.sync_body_weight();

-- ─────────────────────────────────────────────
-- 4) 코치 식단 목표 (코치·애슬릿 쌍마다 1줄)
-- ─────────────────────────────────────────────
create table if not exists public.nutrition_targets (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  athlete_id uuid not null references public.profiles (id) on delete cascade,
  carbs_g int check (carbs_g between 0 and 3000),
  protein_g int check (protein_g between 0 and 1000),
  fat_g int check (fat_g between 0 and 1000),
  kcal int check (kcal between 0 and 20000),
  memo text check (length(memo) <= 500),
  updated_at timestamptz not null default now(),
  unique (coach_id, athlete_id)
);

alter table public.nutrition_targets enable row level security;

drop policy if exists "nutrition: read" on public.nutrition_targets;
create policy "nutrition: read" on public.nutrition_targets
  for select to authenticated
  using (athlete_id = (select auth.uid()) or coach_id = (select auth.uid()));

drop policy if exists "nutrition: coach insert" on public.nutrition_targets;
create policy "nutrition: coach insert" on public.nutrition_targets
  for insert to authenticated
  with check (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id));

drop policy if exists "nutrition: coach update" on public.nutrition_targets;
create policy "nutrition: coach update" on public.nutrition_targets
  for update to authenticated
  using (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id))
  with check (coach_id = (select auth.uid()) and public.is_active_coach_of(athlete_id));

drop policy if exists "nutrition: coach delete" on public.nutrition_targets;
create policy "nutrition: coach delete" on public.nutrition_targets
  for delete to authenticated
  using (coach_id = (select auth.uid()));

-- 식단 목표 알림
create or replace function public.on_nutrition_target()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.notify(new.athlete_id, 'nutrition', 'athlete',
    case when tg_op = 'INSERT' then '식단 목표가 생겼어요' else '식단 목표가 바뀌었어요' end,
    public.profile_name(new.coach_id) || ' 코치: '
      || concat_ws(' · ',
           case when new.kcal is not null then new.kcal || 'kcal' end,
           case when new.carbs_g is not null then '탄 ' || new.carbs_g || 'g' end,
           case when new.protein_g is not null then '단 ' || new.protein_g || 'g' end,
           case when new.fat_g is not null then '지 ' || new.fat_g || 'g' end),
    'nutrition', new.id);
  return new;
end;
$$;

drop trigger if exists nutrition_target_notify on public.nutrition_targets;
create trigger nutrition_target_notify
  after insert or update on public.nutrition_targets
  for each row execute procedure public.on_nutrition_target();

notify pgrst, 'reload schema';

-- 언리미티드 핏 v10: 코치용 데이터 기능
--   1) 운동 기록으로 1RM 자동 갱신 (+ 신기록 알림)
--   2) 최근 7일 RPE 차이 (실제 − 목표) 계산
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- ─────────────────────────────────────────────
-- 종목 이름 → 퍼포먼스 종목 키
--   띄어쓰기·대소문자 무시. 모르는 이름은 null
-- ─────────────────────────────────────────────
create or replace function public.lift_key_of(p_name text)
returns text language sql immutable set search_path = '' as $$
  select case
    when n in ('스쿼트', '백스쿼트', '바벨스쿼트', '바벨백스쿼트', '하이바스쿼트', '로우바스쿼트',
               'squat', 'backsquat', 'barbellsquat', 'barbellbacksquat', 'highbarsquat', 'lowbarsquat')
      then 'squat'
    when n in ('벤치', '벤치프레스', '바벨벤치프레스', '플랫벤치프레스', '바벨벤치',
               'bench', 'benchpress', 'barbellbenchpress', 'flatbenchpress')
      then 'bench'
    when n in ('데드', '데드리프트', '컨벤셔널데드리프트', '컨벤셔널데드', '스모데드리프트', '스모데드', '바벨데드리프트',
               'deadlift', 'conventionaldeadlift', 'sumodeadlift', 'barbelldeadlift')
      then 'deadlift'
    when n in ('오버헤드프레스', '밀리터리프레스', '스탠딩프레스', '바벨오버헤드프레스', 'ohp',
               'overheadpress', 'militarypress', 'standingpress', 'barbelloverheadpress')
      then 'ohp'
    when n in ('중량풀업', '풀업', '턱걸이', '중량턱걸이', 'weightedpullup', 'pullup', 'pull-up', 'weightedpull-up')
      then 'pullup'
    when n in ('중량딥스', '딥스', '중량딥', '딥', 'weighteddip', 'weighteddips', 'dip', 'dips')
      then 'dip'
  end
  from (select lower(regexp_replace(coalesce(p_name, ''), '\s', '', 'g')) as n) x;
$$;

-- 추정 1RM (Epley, 0.5kg 단위). 앱의 estimate1rm 과 같은 공식
create or replace function public.estimate_1rm(p_weight numeric, p_reps int)
returns numeric language sql immutable set search_path = '' as $$
  select case when p_reps <= 1 then p_weight
              else round(round(p_weight * (1 + p_reps / 30.0) * 2) / 2, 1) end;
$$;

-- ─────────────────────────────────────────────
-- 1) 세트 기록 → 1RM 자동 갱신
--   · 기본 종목(이름으로 인식) 또는 애슬릿이 직접 추가한 종목과 이름이 같으면
--   · 1~12회, 무게 > 0 인 세트만
--   · 기존 최고 기록보다 높으면 새 기록(source='auto') 추가 + 애슬릿·코치에게 알림
--   · 기록이 하나도 없으면 첫 기록으로 저장 (알림 없음)
--   · 같은 날 자동 기록은 하나만 (더 높아지면 그 기록을 올림)
--   · 어떤 경우에도 운동 기록 저장은 막지 않음
-- ─────────────────────────────────────────────
create or replace function public.on_log_update_perf()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_key text;
  v_lift_name text;
  v_est numeric;
  v_best numeric;
  v_today date := (now() at time zone 'Asia/Seoul')::date;
  v_auto_today uuid;
  v_coach uuid;
  v_label text;
begin
  if not coalesce(new.done, true) or new.actual_weight is null or new.actual_reps is null
     or new.actual_weight <= 0 or new.actual_reps < 1 or new.actual_reps > 12 then
    return new;
  end if;

  begin
    -- 실제로 한 종목 이름 (종목을 바꿨으면 바꾼 이름)
    select coalesce(nullif(trim(n.actual_name), ''), e.name), pr.coach_id
      into v_name, v_coach
    from public.program_exercises e
    join public.program_days d on d.id = e.day_id
    join public.programs pr on pr.id = d.program_id
    left join public.exercise_notes n on n.exercise_id = e.id
    where e.id = new.exercise_id;

    v_key := public.lift_key_of(v_name);
    if v_key is not null then
      select t.name into v_lift_name from (values
        ('squat', '스쿼트'), ('bench', '벤치 프레스'), ('deadlift', '데드리프트'),
        ('ohp', '오버헤드 프레스'), ('pullup', '중량 풀업'), ('dip', '중량 딥스')) t(key, name)
      where t.key = v_key;
    else
      -- 애슬릿이 직접 추가한 종목과 이름이 같으면 그 종목으로
      select r.lift_name into v_lift_name
      from public.performance_records r
      where r.athlete_id = new.athlete_id and r.lift_key = 'custom'
        and lower(regexp_replace(r.lift_name, '\s', '', 'g')) = lower(regexp_replace(v_name, '\s', '', 'g'))
      limit 1;
      if v_lift_name is null then
        return new;
      end if;
      v_key := 'custom';
    end if;

    v_est := public.estimate_1rm(new.actual_weight, new.actual_reps);
    if v_est > 1000 then
      return new;
    end if;

    select max(value_kg) into v_best
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key
      and (v_key <> 'custom' or lift_name = v_lift_name);

    if v_best is not null and v_est <= v_best then
      return new;
    end if;

    select id into v_auto_today
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key and source = 'auto'
      and recorded_on = v_today and (v_key <> 'custom' or lift_name = v_lift_name)
    limit 1;

    if v_auto_today is not null then
      update public.performance_records set value_kg = v_est where id = v_auto_today;
    else
      insert into public.performance_records (athlete_id, lift_key, lift_name, value_kg, source, recorded_on)
      values (new.athlete_id, v_key, v_lift_name, v_est, 'auto', v_today);
    end if;

    if v_best is not null then
      v_label := v_lift_name || ' 1RM ' || trim_scale(v_best)::text || ' → '
        || trim_scale(v_est)::text || 'kg (' || trim_scale(new.actual_weight)::text
        || 'kg × ' || new.actual_reps || '회)';
      perform public.notify(new.athlete_id, 'record', 'athlete', '🎉 신기록!', v_label, 'perf', null);
      if v_coach is not null and v_coach <> new.athlete_id then
        perform public.notify(v_coach, 'record', 'coach', '🎉 ' || public.profile_name(new.athlete_id) || '님 신기록',
          v_label, 'perf', null);
      end if;
    end if;
  exception when others then
    -- 자동 갱신이 실패해도 운동 기록은 그대로 저장
    null;
  end;
  return new;
end;
$$;

drop trigger if exists log_update_perf on public.workout_logs;
create trigger log_update_perf
  after insert or update of actual_weight, actual_reps, done on public.workout_logs
  for each row execute procedure public.on_log_update_perf();

-- ─────────────────────────────────────────────
-- 2) RPE 차이: 최근 N일 (실제 RPE − 목표 RPE) 평균
--    프로그램 날짜 기준 (시작일이 속한 주의 월요일 + 주차·요일)
-- ─────────────────────────────────────────────
create or replace function public.athlete_rpe_gap(p_athlete uuid, p_days int default 7)
returns table (avg_gap numeric, sets int)
language sql stable security definer set search_path = '' as $$
  select round(avg(l.actual_rpe - e.rpe), 1), count(*)::int
  from public.workout_logs l
  join public.program_exercises e on e.id = l.exercise_id
  join public.program_days d on d.id = e.day_id
  join public.programs pr on pr.id = d.program_id
  where l.athlete_id = p_athlete
    and l.actual_rpe is not null and e.rpe is not null and l.done
    and (date_trunc('week', pr.start_date)::date + (d.week - 1) * 7 + (d.day - 1))
        between (now() at time zone 'Asia/Seoul')::date - (p_days - 1) and (now() at time zone 'Asia/Seoul')::date
    and (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete));
$$;

-- 코치: 내 애슬릿 전원의 최근 7일 RPE 차이 (애슬릿 목록 색깔 표시용)
create or replace function public.my_athletes_rpe_gap(p_days int default 7)
returns table (athlete_id uuid, avg_gap numeric, sets int)
language sql stable security definer set search_path = '' as $$
  select l.athlete_id, g.avg_gap, g.sets
  from public.coaching_links l
  cross join lateral public.athlete_rpe_gap(l.athlete_id, p_days) g
  where l.coach_id = (select auth.uid()) and l.status = 'active' and g.sets > 0;
$$;

notify pgrst, 'reload schema';

-- 언리미티드 핏 v11: 커뮤니티 코치 검색 (전문 분야 · 지역 · 온라인/오프라인)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.profiles add column if not exists coach_tags text[] not null default '{}';
alter table public.profiles add column if not exists coach_online boolean not null default true;
alter table public.profiles add column if not exists coach_offline boolean not null default false;
alter table public.profiles add column if not exists coach_region text;

do $$ begin
  alter table public.profiles add constraint profiles_coach_tags_check
    check (cardinality(coach_tags) <= 5);
exception when duplicate_object then null; end $$;

do $$ begin
  alter table public.profiles add constraint profiles_coach_region_check
    check (coach_region is null or length(coach_region) <= 40);
exception when duplicate_object then null; end $$;

create index if not exists idx_profiles_coach_tags on public.profiles using gin (coach_tags);

notify pgrst, 'reload schema';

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

-- 언리미티드 핏 v13: 영상·피드백 '나에게서 삭제'
--   · 내가 올린 영상/피드백: 기존처럼 모두에게서 삭제 가능
--   · 받은 영상/피드백(코치가 받은 운동 영상, 애슬릿이 받은 피드백): 내 화면에서만 삭제
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

create table if not exists public.video_hidden (
  video_id uuid not null references public.workout_videos (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  hidden_at timestamptz not null default now(),
  primary key (video_id, user_id)
);

alter table public.video_hidden enable row level security;

drop policy if exists "video_hidden: own read" on public.video_hidden;
create policy "video_hidden: own read" on public.video_hidden
  for select to authenticated using (user_id = (select auth.uid()));

-- 내가 볼 수 있는 영상만 숨길 수 있음 (영상 읽기 권한이 그대로 적용됨)
drop policy if exists "video_hidden: own insert" on public.video_hidden;
create policy "video_hidden: own insert" on public.video_hidden
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.workout_videos w where w.id = video_id)
  );

drop policy if exists "video_hidden: own delete" on public.video_hidden;
create policy "video_hidden: own delete" on public.video_hidden
  for delete to authenticated using (user_id = (select auth.uid()));

create index if not exists idx_video_hidden_user on public.video_hidden (user_id);

notify pgrst, 'reload schema';

-- 언리미티드 핏 v14: 프로그램 편집기 업그레이드
--   1) 세트별 처방 (set_plan): [{"reps":"5","weight_kg":100,"percent_1rm":80,"rpe":8}, ...]
--   2) 슈퍼세트 (superset): 앞 종목과 묶음
--   3) 프로그램 템플릿 (코치 전용)
--   4) RPE 차이 계산에 세트별 목표 RPE 반영
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.program_exercises add column if not exists set_plan jsonb;
alter table public.program_exercises add column if not exists superset boolean not null default false;

do $$ begin
  alter table public.program_exercises add constraint program_exercises_set_plan_check
    check (set_plan is null or (jsonb_typeof(set_plan) = 'array' and jsonb_array_length(set_plan) between 1 and 30));
exception when duplicate_object then null; end $$;

-- ─────────────────────────────────────────────
-- 템플릿: 코치가 저장해 두고 다른 애슬릿에게 다시 쓰는 프로그램
--   data: {"days":[{"week":1,"day":1,"title":"하체","exercises":[...]}]}
-- ─────────────────────────────────────────────
create table if not exists public.program_templates (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 80),
  notes text check (length(notes) <= 1000),
  training_days int[] not null default '{1,3,5}',
  week_count int not null default 1 check (week_count between 1 and 52),
  data jsonb not null default '{"days":[]}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_templates_coach on public.program_templates (coach_id, updated_at desc);

alter table public.program_templates enable row level security;

drop policy if exists "templates: own all" on public.program_templates;
create policy "templates: own all" on public.program_templates
  for all to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid()));

-- RPE 차이: 세트별 목표 RPE가 있으면 그걸로 (기존 함수 교체)
create or replace function public.athlete_rpe_gap(p_athlete uuid, p_days int default 7)
returns table (avg_gap numeric, sets int)
language sql stable security definer set search_path = '' as $$
  select round(avg(l.actual_rpe - coalesce((e.set_plan -> (l.set_no - 1) ->> 'rpe')::numeric, e.rpe)), 1),
         count(*)::int
  from public.workout_logs l
  join public.program_exercises e on e.id = l.exercise_id
  join public.program_days d on d.id = e.day_id
  join public.programs pr on pr.id = d.program_id
  where l.athlete_id = p_athlete
    and l.actual_rpe is not null and l.done
    and coalesce((e.set_plan -> (l.set_no - 1) ->> 'rpe')::numeric, e.rpe) is not null
    and (date_trunc('week', pr.start_date)::date + (d.week - 1) * 7 + (d.day - 1))
        between (now() at time zone 'Asia/Seoul')::date - (p_days - 1) and (now() at time zone 'Asia/Seoul')::date
    and (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete));
$$;

notify pgrst, 'reload schema';

-- 언리미티드 핏 v15: RPE 차트로 1RM 추정
--   RPE와 횟수 → 1RM 대비 % (RTS 방식 RPE 차트)
--   운동 기록에 RPE가 있으면 그 %로 1RM을 추정 (없으면 기존 Epley 공식)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- RPE 차트: 횟수(1~12) · RPE(6~10, 0.5 단위) → 1RM 대비 %. 범위 밖이면 null
create or replace function public.rpe_percent(p_reps int, p_rpe numeric)
returns numeric language sql immutable set search_path = '' as $$
  select (array[100,97.8,95.5,93.9,92.2,90.7,89.2,87.8,86.3,85.0,83.7,82.4,81.1,79.9,78.6,
                77.4,76.2,75.1,73.9,72.3,70.7,69.4,68.0,66.7,65.3,64.0,62.6,61.3,59.9,58.6])
         [((p_reps - 1) * 2 + ((10 - round(p_rpe * 2) / 2) * 2))::int + 1]
  where p_reps between 1 and 12 and p_rpe between 6 and 10
    and ((p_reps - 1) * 2 + ((10 - round(p_rpe * 2) / 2) * 2)) <= 29;
$$;

-- 추정 1RM: RPE가 있으면 RPE 차트, 없으면 Epley (0.5kg 단위)
create or replace function public.estimate_1rm_rpe(p_weight numeric, p_reps int, p_rpe numeric)
returns numeric language sql immutable set search_path = '' as $$
  select coalesce(
    round(round(p_weight / public.rpe_percent(p_reps, p_rpe) * 100 * 2) / 2, 1),
    public.estimate_1rm(p_weight, p_reps));
$$;

-- 1RM 자동 갱신: RPE 반영 (기존 함수 교체)
create or replace function public.on_log_update_perf()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_key text;
  v_lift_name text;
  v_est numeric;
  v_best numeric;
  v_today date := (now() at time zone 'Asia/Seoul')::date;
  v_auto_today uuid;
  v_coach uuid;
  v_label text;
begin
  if not coalesce(new.done, true) or new.actual_weight is null or new.actual_reps is null
     or new.actual_weight <= 0 or new.actual_reps < 1 or new.actual_reps > 12 then
    return new;
  end if;

  begin
    -- 실제로 한 종목 이름 (종목을 바꿨으면 바꾼 이름)
    select coalesce(nullif(trim(n.actual_name), ''), e.name), pr.coach_id
      into v_name, v_coach
    from public.program_exercises e
    join public.program_days d on d.id = e.day_id
    join public.programs pr on pr.id = d.program_id
    left join public.exercise_notes n on n.exercise_id = e.id
    where e.id = new.exercise_id;

    v_key := public.lift_key_of(v_name);
    if v_key is not null then
      select t.name into v_lift_name from (values
        ('squat', '스쿼트'), ('bench', '벤치 프레스'), ('deadlift', '데드리프트'),
        ('ohp', '오버헤드 프레스'), ('pullup', '중량 풀업'), ('dip', '중량 딥스')) t(key, name)
      where t.key = v_key;
    else
      -- 애슬릿이 직접 추가한 종목과 이름이 같으면 그 종목으로
      select r.lift_name into v_lift_name
      from public.performance_records r
      where r.athlete_id = new.athlete_id and r.lift_key = 'custom'
        and lower(regexp_replace(r.lift_name, '\s', '', 'g')) = lower(regexp_replace(v_name, '\s', '', 'g'))
      limit 1;
      if v_lift_name is null then
        return new;
      end if;
      v_key := 'custom';
    end if;

    v_est := public.estimate_1rm_rpe(new.actual_weight, new.actual_reps, new.actual_rpe);
    if v_est > 1000 then
      return new;
    end if;

    select max(value_kg) into v_best
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key
      and (v_key <> 'custom' or lift_name = v_lift_name);

    if v_best is not null and v_est <= v_best then
      return new;
    end if;

    select id into v_auto_today
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key and source = 'auto'
      and recorded_on = v_today and (v_key <> 'custom' or lift_name = v_lift_name)
    limit 1;

    if v_auto_today is not null then
      update public.performance_records set value_kg = v_est where id = v_auto_today;
    else
      insert into public.performance_records (athlete_id, lift_key, lift_name, value_kg, source, recorded_on)
      values (new.athlete_id, v_key, v_lift_name, v_est, 'auto', v_today);
    end if;

    if v_best is not null then
      v_label := v_lift_name || ' 1RM ' || trim_scale(v_best)::text || ' → '
        || trim_scale(v_est)::text || 'kg (' || trim_scale(new.actual_weight)::text
        || 'kg × ' || new.actual_reps || '회'
        || case when new.actual_rpe between 6 and 10 then ' @RPE ' || trim_scale(new.actual_rpe)::text else '' end
        || ')';
      perform public.notify(new.athlete_id, 'record', 'athlete', '🎉 신기록!', v_label, 'perf', null);
      if v_coach is not null and v_coach <> new.athlete_id then
        perform public.notify(v_coach, 'record', 'coach', '🎉 ' || public.profile_name(new.athlete_id) || '님 신기록',
          v_label, 'perf', null);
      end if;
    end if;
  exception when others then
    -- 자동 갱신이 실패해도 운동 기록은 그대로 저장
    null;
  end;
  return new;
end;
$$;

notify pgrst, 'reload schema';

-- 언리미티드 핏 v16: 프로필 사진 · 코치 인스타그램
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.profiles add column if not exists avatar_url text;
alter table public.profiles add column if not exists instagram text;

-- 인스타그램 아이디: 영문·숫자·마침표·밑줄 1~30자 (@ 없이)
do $$ begin
  alter table public.profiles add constraint profiles_instagram_check
    check (instagram is null or instagram ~ '^[A-Za-z0-9._]{1,30}$');
exception when duplicate_object then null; end $$;

-- 프로필 사진 주소는 우리 저장소(avatars)의 주소만 허용
do $$ begin
  alter table public.profiles add constraint profiles_avatar_url_check
    check (avatar_url is null or (length(avatar_url) <= 500 and avatar_url like '%/storage/v1/object/public/avatars/%'));
exception when duplicate_object then null; end $$;

-- ─────────────────────────────────────────────
-- 프로필 사진 저장소 (공개 · 사진만 · 2MB)
--   파일 경로: {내 id}/{파일명}
-- ─────────────────────────────────────────────
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = true, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

drop policy if exists "avatars: upload own folder" on storage.objects;
create policy "avatars: upload own folder" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "avatars: update own" on storage.objects;
create policy "avatars: update own" on storage.objects
  for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "avatars: read own" on storage.objects;
create policy "avatars: read own" on storage.objects
  for select to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "avatars: delete own" on storage.objects;
create policy "avatars: delete own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);

notify pgrst, 'reload schema';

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


-- 언리미티드 핏 v18: 메시지 번역 (번역 결과 저장)
--   번역은 서버 함수(Edge Function "translate")가 해요. 앱에는 번역 API 키가 없어요.
--   한 번 번역한 메시지는 여기에 저장 → 다시 볼 때는 바로 보여요 (비용 X)
--   번역 키를 아직 안 넣었어도 이 SQL은 실행해 두면 돼요.
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

create table if not exists public.message_translations (
  message_id uuid not null references public.messages (id) on delete cascade,
  lang text not null check (lang in ('en', 'ko')),
  body text not null check (length(body) <= 6000),
  provider text not null default '',
  requested_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (message_id, lang)
);

create index if not exists idx_message_translations_user
  on public.message_translations (requested_by, created_at desc);

alter table public.message_translations enable row level security;

-- 읽기: 그 대화방 사람만
drop policy if exists "message_translations: members read" on public.message_translations;
create policy "message_translations: members read" on public.message_translations
  for select to authenticated
  using (exists (select 1 from public.messages m
                 where m.id = message_id and public.is_room_member(m.room_id)));

-- 쓰기: 앱에서는 불가 (서버 번역 함수만 저장)
revoke insert, update, delete on public.message_translations from anon, authenticated;

notify pgrst, 'reload schema';


-- 언리미티드 핏 v19: 코치 "오늘 할 일" 대시보드 + 프로그램 수행률
--   애슬릿마다: 안 본 영상, 최근 7일 빠진 운동, 오늘 운동·체크인, 수행률(%), RPE 차이
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 프로그램 날짜 → 실제 날짜 (앱의 programDate 와 같은 계산)
create or replace function public.program_day_date(p_start date, p_week int, p_day int)
returns date language sql immutable set search_path = '' as $$
  select date_trunc('week', p_start)::date + (p_week - 1) * 7 + (p_day - 1);
$$;

-- 기간 안 수행률: 계획 세트 중 완료한 세트 비율 (0~100, 계획이 없으면 null)
--   p_from ~ p_to 날짜의 운동만 (오늘 이후 날짜는 빼고 부르기)
create or replace function public.athlete_adherence(
  p_athlete uuid, p_from date, p_to date, p_program uuid default null)
returns table (planned int, done int, pct numeric)
language sql stable security definer set search_path = '' as $$
  with ex as (
    select e.id,
           greatest(coalesce(jsonb_array_length(case when jsonb_typeof(e.set_plan) = 'array'
                                                     then e.set_plan end), e.sets, 1), 1) as planned
    from public.programs pr
    join public.program_days d on d.program_id = pr.id
    join public.program_exercises e on e.day_id = d.id
    where pr.athlete_id = p_athlete
      and (p_program is null or pr.id = p_program)
      and public.program_day_date(pr.start_date, d.week, d.day) between p_from and p_to
      and (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete))
  )
  select coalesce(sum(ex.planned), 0)::int,
         coalesce(sum(least(
           (select count(*) from public.workout_logs l where l.exercise_id = ex.id and l.done),
           ex.planned)), 0)::int,
         case when coalesce(sum(ex.planned), 0) = 0 then null
              else round(100.0 * sum(least(
                     (select count(*) from public.workout_logs l where l.exercise_id = ex.id and l.done),
                     ex.planned)) / sum(ex.planned)) end
  from ex;
$$;

-- 코치 대시보드: 코칭 중인 애슬릿마다 한 줄
--   p_today: 앱 기기의 오늘 날짜 (시간대 차이 방지)
create or replace function public.coach_dashboard(p_today date default null)
returns table (
  athlete_id uuid,
  athlete_name text,
  unseen_videos int,      -- 코치가 아직 안 본 운동 영상
  missed_days int,        -- 최근 7일(오늘 제외) 운동 날인데 기록이 하나도 없는 날
  today_planned boolean,  -- 오늘 운동 있음
  today_done_sets int,    -- 오늘 완료한 세트
  today_planned_sets int, -- 오늘 계획 세트
  checkin_today boolean,  -- 오늘 체크인 했음
  last_checkin date,
  adherence_7d numeric,   -- 최근 7일 수행률 (%)
  adherence_28d numeric,  -- 최근 28일 수행률 (%)
  rpe_gap numeric,        -- 최근 7일 실제 RPE − 목표 RPE 평균
  rpe_sets int
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := (select auth.uid());
  v_today date := coalesce(p_today, (now() at time zone 'Asia/Seoul')::date);
begin
  if v_me is null then
    raise exception '로그인이 필요해요.';
  end if;
  return query
  with ath as (
    select l.athlete_id as aid, coalesce(p.name, '') as aname
    from public.coaching_links l
    join public.profiles p on p.id = l.athlete_id
    where l.coach_id = v_me and l.status = 'active'
  ),
  days as (
    -- 이 코치가 만든 프로그램의 운동 날 (종목이 있는 날만)
    select pr.athlete_id as aid, d.id as day_id,
           public.program_day_date(pr.start_date, d.week, d.day) as dt
    from public.programs pr
    join public.program_days d on d.program_id = pr.id
    where pr.coach_id = v_me
      and pr.athlete_id in (select aid from ath)
      and not exists (select 1 from public.program_deleted x
                      where x.program_id = pr.id and x.user_id = v_me)
      and exists (select 1 from public.program_exercises e where e.day_id = d.id)
  ),
  day_stat as (
    select dy.aid, dy.dt,
           (select coalesce(sum(greatest(coalesce(jsonb_array_length(case when jsonb_typeof(e.set_plan) = 'array'
                                                                       then e.set_plan end), e.sets, 1), 1)), 0)
              from public.program_exercises e where e.day_id = dy.day_id)::int as planned,
           (select count(*) from public.workout_logs l
              join public.program_exercises e on e.id = l.exercise_id
              where e.day_id = dy.day_id and l.done)::int as done
    from days dy
    where dy.dt between v_today - 27 and v_today
  )
  select a.aid,
         a.aname,
         (select count(*)::int from public.workout_videos v
            where v.athlete_id = a.aid and v.coach_id = v_me and v.kind = 'workout'
              and v.coach_seen_at is null and v.deleted_at is null
              and not exists (select 1 from public.video_hidden h
                              where h.video_id = v.id and h.user_id = v_me)),
         (select count(*)::int from day_stat s
            where s.aid = a.aid and s.dt between v_today - 7 and v_today - 1 and s.done = 0),
         exists (select 1 from day_stat s where s.aid = a.aid and s.dt = v_today),
         (select coalesce(sum(s.done), 0)::int from day_stat s where s.aid = a.aid and s.dt = v_today),
         (select coalesce(sum(s.planned), 0)::int from day_stat s where s.aid = a.aid and s.dt = v_today),
         exists (select 1 from public.daily_checkins c where c.athlete_id = a.aid and c.day = v_today),
         (select max(c.day) from public.daily_checkins c where c.athlete_id = a.aid),
         (select case when sum(s.planned) > 0
                      then round(100.0 * sum(least(s.done, s.planned)) / sum(s.planned)) end
            from day_stat s where s.aid = a.aid and s.dt between v_today - 6 and v_today),
         (select case when sum(s.planned) > 0
                      then round(100.0 * sum(least(s.done, s.planned)) / sum(s.planned)) end
            from day_stat s where s.aid = a.aid),
         g.avg_gap,
         coalesce(g.sets, 0)
  from ath a
  left join lateral public.athlete_rpe_gap(a.aid, 7) g on true
  order by a.aname;
end;
$$;

revoke execute on function public.coach_dashboard(date) from public, anon;
grant execute on function public.coach_dashboard(date) to authenticated;

notify pgrst, 'reload schema';


-- 언리미티드 핏 v20: 메시지로 사진·영상 보내기
--   파일은 비공개 저장소 chat-media 에 저장, 그 대화방 사람만 볼 수 있어요.
--   파일 경로: {대화방 id}/{보낸 사람 id}/{파일명}
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.messages add column if not exists media_path text;
alter table public.messages add column if not exists media_type text;

do $$ begin
  alter table public.messages add constraint messages_media_type_check
    check (media_type is null or media_type in ('image', 'video'));
exception when duplicate_object then null; end $$;

-- 사진·영상만 보낼 때는 글이 비어도 OK
alter table public.messages drop constraint if exists messages_body_check;
do $$ begin
  alter table public.messages add constraint messages_body_or_media_check
    check (length(body) <= 2000 and (length(trim(body)) >= 1 or media_path is not null));
exception when duplicate_object then null; end $$;

-- 파일은 그 대화방 · 보낸 사람 폴더 것만
do $$ begin
  alter table public.messages add constraint messages_media_path_check
    check (media_path is null
           or (media_type is not null
               and length(media_path) <= 300
               and media_path like room_id::text || '/' || sender_id::text || '/%'));
exception when duplicate_object then null; end $$;

-- 대화방 목록 미리보기: 글이 없으면 📷 사진 / 🎬 영상
create or replace function public.message_preview(p_body text, p_media text)
returns text language sql immutable set search_path = '' as $$
  select coalesce(nullif(left(p_body, 100), ''),
                  case p_media when 'image' then '📷 사진' when 'video' then '🎬 영상' end);
$$;

create or replace function public.on_message_insert()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  update public.chat_rooms
     set last_message = public.message_preview(new.body, new.media_type),
         last_message_at = new.created_at
   where id = new.room_id;
  return new;
end;
$$;

create or replace function public.on_message_delete()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  update public.chat_rooms r
     set last_message = m.body_preview, last_message_at = m.created_at
    from (
      select public.message_preview(body, media_type) as body_preview, created_at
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

-- 저장소 폴더 이름(대화방 id)으로 대화방 사람인지 (잘못된 이름이면 false)
create or replace function public.is_room_member_folder(p_folder text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  return public.is_room_member(p_folder::uuid);
exception when others then
  return false;
end;
$$;

-- ─────────────────────────────────────────────
-- 메시지 사진·영상 저장소 (비공개 · 50MB)
-- ─────────────────────────────────────────────
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('chat-media', 'chat-media', false, 52428800,
        array['image/jpeg', 'image/png', 'image/webp', 'image/gif',
              'video/mp4', 'video/quicktime', 'video/webm', 'video/x-matroska'])
on conflict (id) do update
  set public = false, file_size_limit = 52428800,
      allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'image/gif',
                                 'video/mp4', 'video/quicktime', 'video/webm', 'video/x-matroska'];

drop policy if exists "chat-media: upload to my rooms" on storage.objects;
create policy "chat-media: upload to my rooms" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'chat-media'
              and (storage.foldername(name))[2] = (select auth.uid())::text
              and public.is_room_member_folder((storage.foldername(name))[1]));

drop policy if exists "chat-media: room members read" on storage.objects;
create policy "chat-media: room members read" on storage.objects
  for select to authenticated
  using (bucket_id = 'chat-media'
         and public.is_room_member_folder((storage.foldername(name))[1]));

drop policy if exists "chat-media: delete own" on storage.objects;
create policy "chat-media: delete own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'chat-media'
         and (storage.foldername(name))[2] = (select auth.uid())::text);

notify pgrst, 'reload schema';


-- 언리미티드 핏 v21: 코치 후기·평점 + 자격 인증 배지
--   후기: 실제로 코칭(프로그램)을 받은 애슬릿만, 코칭 1건당 1개. 익명 선택 가능. 코치는 답글
--   자격 인증: 코치가 자격증 사진을 올리면 운영자가 Supabase에서 승인 → "인증 코치" 배지
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- ═════════════════════════════════════════════
-- 1) 후기·평점
-- ═════════════════════════════════════════════
create table if not exists public.coach_reviews (
  id uuid primary key default gen_random_uuid(),
  link_id uuid not null unique references public.coaching_links (id) on delete cascade,
  coach_id uuid not null references public.profiles (id) on delete cascade,
  athlete_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  rating smallint not null check (rating between 1 and 5),
  body text not null default '' check (length(body) <= 1000),
  anonymous boolean not null default false,
  reply text check (reply is null or length(reply) <= 1000),
  replied_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_coach_reviews_coach on public.coach_reviews (coach_id, created_at desc);

alter table public.coach_reviews enable row level security;

-- 후기를 쓸 수 있는지: 내 코칭(진행 중 또는 종료) + 그 코치에게 프로그램을 받은 적 있음
create or replace function public.can_review_link(p_link uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.coaching_links l
    where l.id = p_link
      and l.athlete_id = (select auth.uid())
      and l.status in ('active', 'ended')
      and exists (select 1 from public.programs p
                  where p.coach_id = l.coach_id and p.athlete_id = l.athlete_id)
  );
$$;

-- 직접 읽기는 내가 쓴 후기와 내가 받은 후기만 (다른 사람에게는 아래 함수로, 익명이면 이름 숨김)
drop policy if exists "coach_reviews: own read" on public.coach_reviews;
create policy "coach_reviews: own read" on public.coach_reviews
  for select to authenticated
  using (athlete_id = (select auth.uid()) or coach_id = (select auth.uid()));

drop policy if exists "coach_reviews: write own" on public.coach_reviews;
create policy "coach_reviews: write own" on public.coach_reviews
  for insert to authenticated
  with check (athlete_id = (select auth.uid()) and public.can_review_link(link_id)
              and coach_id = (select l.coach_id from public.coaching_links l where l.id = link_id));

drop policy if exists "coach_reviews: update own" on public.coach_reviews;
create policy "coach_reviews: update own" on public.coach_reviews
  for update to authenticated
  using (athlete_id = (select auth.uid()))
  with check (athlete_id = (select auth.uid()));

drop policy if exists "coach_reviews: delete own" on public.coach_reviews;
create policy "coach_reviews: delete own" on public.coach_reviews
  for delete to authenticated
  using (athlete_id = (select auth.uid()));

-- 애슬릿은 별점·내용·익명만 바꿀 수 있음 (코치·답글·코칭은 그대로)
create or replace function public.guard_review_update()
returns trigger language plpgsql set search_path = '' as $$
begin
  if (select auth.uid()) is null then
    return new; -- 운영자(대시보드)
  end if;
  new.link_id := old.link_id;
  new.coach_id := old.coach_id;
  new.athlete_id := old.athlete_id;
  new.created_at := old.created_at;
  if coalesce(current_setting('uf.review_reply', true), '') <> 'on' then
    new.reply := old.reply;
    new.replied_at := old.replied_at;
    new.updated_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists coach_reviews_guard on public.coach_reviews;
create trigger coach_reviews_guard
  before update on public.coach_reviews
  for each row execute procedure public.guard_review_update();

-- 코치 답글 (빈 글이면 답글 삭제)
create or replace function public.reply_review(p_review uuid, p_reply text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.coach_reviews
                 where id = p_review and coach_id = (select auth.uid())) then
    raise exception '내가 받은 후기가 아니에요.';
  end if;
  perform set_config('uf.review_reply', 'on', true);
  update public.coach_reviews
     set reply = nullif(left(trim(p_reply), 1000), ''),
         replied_at = case when nullif(trim(p_reply), '') is null then null else now() end
   where id = p_review;
  perform set_config('uf.review_reply', 'off', true);
end;
$$;

-- 코치 후기 목록 (누구나, 익명이면 이름 숨김)
create or replace function public.coach_reviews_of(p_coach uuid)
returns table (
  id uuid, rating smallint, body text, author text, is_mine boolean,
  reply text, replied_at timestamptz, created_at timestamptz, updated_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select r.id, r.rating, r.body,
         case when r.anonymous then null else coalesce(p.name, '') end,
         r.athlete_id = (select auth.uid()),
         r.reply, r.replied_at, r.created_at, r.updated_at
  from public.coach_reviews r
  left join public.profiles p on p.id = r.athlete_id
  where r.coach_id = p_coach and (select auth.uid()) is not null
  order by r.created_at desc;
$$;

-- ═════════════════════════════════════════════
-- 2) 자격 인증
-- ═════════════════════════════════════════════
create table if not exists public.coach_certs (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 80),
  issuer text not null default '' check (length(issuer) <= 80),
  image_path text check (image_path is null or length(image_path) <= 300),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  admin_note text check (admin_note is null or length(admin_note) <= 300),
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_coach_certs_coach on public.coach_certs (coach_id);

alter table public.coach_certs enable row level security;

drop policy if exists "coach_certs: own read" on public.coach_certs;
create policy "coach_certs: own read" on public.coach_certs
  for select to authenticated
  using (coach_id = (select auth.uid()));

drop policy if exists "coach_certs: own insert" on public.coach_certs;
create policy "coach_certs: own insert" on public.coach_certs
  for insert to authenticated
  with check (coach_id = (select auth.uid()) and status = 'pending'
              and (image_path is null or image_path like (select auth.uid())::text || '/%'));

drop policy if exists "coach_certs: own delete" on public.coach_certs;
create policy "coach_certs: own delete" on public.coach_certs
  for delete to authenticated
  using (coach_id = (select auth.uid()));
-- 수정(승인)은 운영자만: Supabase 대시보드 → Table Editor → coach_certs → status 를 approved 로

-- 운영자가 승인하면 확인 시각 기록
create or replace function public.on_cert_review()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status is distinct from old.status then
    new.reviewed_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists coach_certs_review on public.coach_certs;
create trigger coach_certs_review
  before update on public.coach_certs
  for each row execute procedure public.on_cert_review();

-- 승인된 자격만 공개
create or replace function public.coach_certs_of(p_coach uuid)
returns table (title text, issuer text, reviewed_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select c.title, c.issuer, c.reviewed_at
  from public.coach_certs c
  where c.coach_id = p_coach and c.status = 'approved' and (select auth.uid()) is not null
  order by c.reviewed_at;
$$;

-- 코치 목록용: 평점 · 후기 수 · 인증 여부
create or replace function public.coach_trust()
returns table (coach_id uuid, rating_avg numeric, rating_count int, verified boolean)
language sql stable security definer set search_path = '' as $$
  select p.id,
         (select round(avg(r.rating), 1) from public.coach_reviews r where r.coach_id = p.id),
         (select count(*)::int from public.coach_reviews r where r.coach_id = p.id),
         exists (select 1 from public.coach_certs c where c.coach_id = p.id and c.status = 'approved')
  from public.profiles p
  where p.coach_enabled and (select auth.uid()) is not null;
$$;

-- 자격증 사진 저장소 (비공개 · 사진만 · 5MB). 경로: {내 id}/{파일명}
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('certs', 'certs', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = false, file_size_limit = 5242880, allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

drop policy if exists "certs: upload own folder" on storage.objects;
create policy "certs: upload own folder" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'certs' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "certs: read own" on storage.objects;
create policy "certs: read own" on storage.objects
  for select to authenticated
  using (bucket_id = 'certs' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "certs: delete own" on storage.objects;
create policy "certs: delete own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'certs' and (storage.foldername(name))[1] = (select auth.uid())::text);

notify pgrst, 'reload schema';


-- 언리미티드 핏 v22: 주간·월간 성장 리포트
--   기간 요약(운동한 날·세트·수행률·볼륨·RPE·체중·수면·컨디션) + 주별 추이
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 기간 요약 (애슬릿 본인 또는 담당 코치)
create or replace function public.athlete_period_stats(p_athlete uuid, p_from date, p_to date)
returns table (
  planned_sets int, done_sets int, adherence numeric, sessions int,
  volume_kg numeric, avg_rpe numeric,
  weight_start numeric, weight_end numeric,
  avg_sleep numeric, avg_condition numeric, checkins int)
language sql stable security definer set search_path = '' as $$
  with allowed as (
    select (p_athlete = (select auth.uid()) or public.can_coach_view_athlete(p_athlete)) as ok
  ),
  ex as (
    select e.id, public.program_day_date(pr.start_date, d.week, d.day) as dt,
           greatest(coalesce(jsonb_array_length(case when jsonb_typeof(e.set_plan) = 'array'
                                                     then e.set_plan end), e.sets, 1), 1) as planned
    from public.programs pr
    join public.program_days d on d.program_id = pr.id
    join public.program_exercises e on e.day_id = d.id
    where pr.athlete_id = p_athlete
      and public.program_day_date(pr.start_date, d.week, d.day) between p_from and p_to
      and (select ok from allowed)
  ),
  lg as (
    select ex.dt, l.actual_weight, l.actual_reps, l.actual_rpe
    from ex join public.workout_logs l on l.exercise_id = ex.id and l.done
  ),
  ck as (
    select c.* from public.daily_checkins c
    where c.athlete_id = p_athlete and c.day between p_from and p_to and (select ok from allowed)
  )
  select
    (select coalesce(sum(planned), 0)::int from ex),
    (select count(*)::int from lg),
    (select case when sum(ex.planned) > 0 then round(100.0 * sum(least(
              (select count(*) from public.workout_logs l where l.exercise_id = ex.id and l.done),
              ex.planned)) / sum(ex.planned)) end from ex),
    (select count(distinct dt)::int from lg),
    (select coalesce(round(sum(coalesce(actual_weight, 0) * coalesce(actual_reps, 0))), 0) from lg),
    (select round(avg(actual_rpe), 1) from lg where actual_rpe is not null),
    (select weight_kg from ck where weight_kg is not null order by day asc limit 1),
    (select weight_kg from ck where weight_kg is not null order by day desc limit 1),
    (select round(avg(sleep_hours), 1) from ck),
    (select round(avg(condition), 1) from ck),
    (select count(*)::int from ck);
$$;

-- 주별 추이 (최근 p_weeks주, 월요일 시작). 그래프용
create or replace function public.athlete_weekly_stats(p_athlete uuid, p_weeks int, p_today date)
returns table (week_start date, planned_sets int, done_sets int, volume_kg numeric, sessions int)
language sql stable security definer set search_path = '' as $$
  with w as (
    select (date_trunc('week', p_today)::date - (g * 7)) as ws
    from generate_series(0, least(greatest(p_weeks, 1), 52) - 1) g
  )
  select w.ws, s.planned_sets, s.done_sets, s.volume_kg, s.sessions
  from w
  cross join lateral public.athlete_period_stats(p_athlete, w.ws, least(w.ws + 6, p_today)) s
  order by w.ws;
$$;

notify pgrst, 'reload schema';


-- 언리미티드 핏 v23: 코치 종목 라이브러리 (시범 영상 · 자세 포인트)
--   코치가 종목마다 시범 영상·자세 포인트를 한 번 등록 → 그 코치의 프로그램에서 같은 이름 종목에 자동 표시
--   (이름은 띄어쓰기·대소문자 무시: "백 스쿼트" = "백스쿼트")
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

create or replace function public.norm_exercise_name(p text)
returns text language sql immutable set search_path = '' as $$
  select lower(regexp_replace(coalesce(p, ''), '\s', '', 'g'));
$$;

create table if not exists public.coach_exercises (
  id uuid primary key default gen_random_uuid(),
  coach_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 60),
  name_key text generated always as (public.norm_exercise_name(name)) stored,
  cues text not null default '' check (length(cues) <= 1500),
  video_path text check (video_path is null or length(video_path) <= 300),
  video_url text check (video_url is null or (length(video_url) <= 500 and video_url ~ '^https?://')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (coach_id, name_key)
);

alter table public.coach_exercises enable row level security;

-- 이 코치에게 프로그램을 받은 애슬릿인지
create or replace function public.has_program_from(p_coach uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.programs
                 where coach_id = p_coach and athlete_id = (select auth.uid()));
$$;

create or replace function public.has_program_from_folder(p_folder text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  return public.has_program_from(p_folder::uuid);
exception when others then
  return false;
end;
$$;

drop policy if exists "coach_exercises: read" on public.coach_exercises;
create policy "coach_exercises: read" on public.coach_exercises
  for select to authenticated
  using (coach_id = (select auth.uid()) or public.has_program_from(coach_id));

drop policy if exists "coach_exercises: own insert" on public.coach_exercises;
create policy "coach_exercises: own insert" on public.coach_exercises
  for insert to authenticated
  with check (coach_id = (select auth.uid())
              and (video_path is null or video_path like (select auth.uid())::text || '/%'));

drop policy if exists "coach_exercises: own update" on public.coach_exercises;
create policy "coach_exercises: own update" on public.coach_exercises
  for update to authenticated
  using (coach_id = (select auth.uid()))
  with check (coach_id = (select auth.uid())
              and (video_path is null or video_path like (select auth.uid())::text || '/%'));

drop policy if exists "coach_exercises: own delete" on public.coach_exercises;
create policy "coach_exercises: own delete" on public.coach_exercises
  for delete to authenticated
  using (coach_id = (select auth.uid()));

-- 시범 영상 저장소 (비공개 · 50MB). 경로: {코치 id}/{파일명}
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('demo-videos', 'demo-videos', false, 52428800,
        array['video/mp4', 'video/quicktime', 'video/webm', 'video/x-matroska'])
on conflict (id) do update
  set public = false, file_size_limit = 52428800,
      allowed_mime_types = array['video/mp4', 'video/quicktime', 'video/webm', 'video/x-matroska'];

drop policy if exists "demo-videos: upload own" on storage.objects;
create policy "demo-videos: upload own" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'demo-videos' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "demo-videos: read" on storage.objects;
create policy "demo-videos: read" on storage.objects
  for select to authenticated
  using (bucket_id = 'demo-videos'
         and ((storage.foldername(name))[1] = (select auth.uid())::text
              or public.has_program_from_folder((storage.foldername(name))[1])));

drop policy if exists "demo-videos: delete own" on storage.objects;
create policy "demo-videos: delete own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'demo-videos' and (storage.foldername(name))[1] = (select auth.uid())::text);

notify pgrst, 'reload schema';

-- 언리미티드 핏 v24: 셀프 코칭 (코치 = 나 자신)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.
--  · 코칭 관계를 "나 → 나"로 만들어서, 코치 기능(프로그램 작성·기록·영상)을 혼자 쓰기
--  · 셀프 코칭은 아래 함수로만 시작/종료 (신청·결제·후기·공개 대상 아님)

-- 1) "코치 ≠ 애슬릿" 규칙 → 셀프 코칭만 예외 (진행/종료 상태, 요금제 없음)
do $$
declare r record;
begin
  for r in
    select conname from pg_constraint
    where conrelid = 'public.coaching_links'::regclass and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%coach_id <> athlete_id%'
      and conname <> 'coaching_links_self_check'
  loop
    execute format('alter table public.coaching_links drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.coaching_links drop constraint if exists coaching_links_self_check;
alter table public.coaching_links add constraint coaching_links_self_check
  check (coach_id <> athlete_id
         or (status in ('active', 'ended') and plan_id is null and not is_public));

-- 2) 셀프 코칭 시작 / 다시 시작
create or replace function public.start_self_coaching()
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_link uuid;
begin
  if v_me is null then
    raise exception '로그인이 필요해요.';
  end if;
  perform set_config('uf.system', 'on', true);
  select id into v_link from public.coaching_links
   where coach_id = v_me and athlete_id = v_me;
  if v_link is null then
    insert into public.coaching_links (coach_id, athlete_id, status, message)
    values (v_me, v_me, 'active', '셀프 코칭')
    returning id into v_link;
  else
    update public.coaching_links
       set status = 'active', end_reason = null, is_public = false, plan_id = null
     where id = v_link;
  end if;
  perform set_config('uf.system', 'off', true);
  return v_link;
end;
$$;
revoke execute on function public.start_self_coaching() from public, anon;
grant execute on function public.start_self_coaching() to authenticated;

-- 3) 셀프 코칭 끝내기 (사유 없이)
create or replace function public.end_self_coaching()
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
  perform set_config('uf.system', 'on', true);
  update public.coaching_links
     set status = 'ended', end_reason = '셀프 코칭 종료'
   where coach_id = v_me and athlete_id = v_me and status = 'active';
  perform set_config('uf.system', 'off', true);
end;
$$;
revoke execute on function public.end_self_coaching() from public, anon;
grant execute on function public.end_self_coaching() to authenticated;

-- 4) 셀프 코칭: 내가 한 일로 나에게 코치/애슬릿 알림 보내지 않기 (신기록 알림은 유지)
create or replace function public.notify(
  p_user uuid, p_kind text, p_mode text, p_title text, p_body text,
  p_link_type text, p_link_id uuid)
returns void
language sql security definer
set search_path = ''
as $$
  insert into public.notifications (user_id, kind, mode, title, body, link_type, link_id)
  select p_user, p_kind, p_mode, p_title, p_body, p_link_type, p_link_id
  where p_user is not null
    -- 내 신기록 알림은 받고, 나머지(코치↔애슬릿 알림)는 내가 한 일이면 안 보냄
    and (p_user is distinct from (select auth.uid())
         or (p_kind = 'record' and p_mode = 'athlete'));
$$;
revoke execute on function public.notify(uuid, text, text, text, text, text, uuid) from public, anon, authenticated;

-- 5) 커뮤니티 코칭 인원에서 셀프 코칭 제외
create or replace function public.coach_stats()
returns table (coach_id uuid, active_count int, public_count int)
language sql stable security definer
set search_path = ''
as $$
  select p.id,
         case when p.show_athlete_count or p.id = (select auth.uid()) then
           (select count(*)::int from public.coaching_links l
             where l.coach_id = p.id and l.athlete_id <> p.id and l.status = 'active')
         end,
         (select count(*)::int from public.coaching_links l
           where l.coach_id = p.id and l.athlete_id <> p.id and l.status = 'active' and l.is_public)
  from public.profiles p
  where p.coach_enabled;
$$;

-- 6) 셀프 코칭에는 후기 못 씀
create or replace function public.can_review_link(p_link uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.coaching_links l
    where l.id = p_link
      and l.athlete_id = (select auth.uid())
      and l.coach_id <> l.athlete_id
      and l.status in ('active', 'ended')
      and exists (select 1 from public.programs p
                  where p.coach_id = l.coach_id and p.athlete_id = l.athlete_id)
  );
$$;

-- 7) 셀프 코칭 중이어도 탈퇴 가능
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
  if exists (select 1 from public.coaching_links
             where coach_id = v_me and athlete_id <> v_me and status = 'active') then
    raise exception '코칭 중인 애슬릿이 있어요. 코치 모드에서 코칭을 먼저 종료해 주세요.';
  end if;
  delete from auth.users where id = v_me;
end;
$$;

-- 8) 내가 짠 프로그램은 진행 중이어도 지울 수 있음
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
        pr.coach_id = pr.athlete_id
        or public.program_end_date(pr.id) < (now() at time zone 'Asia/Seoul')::date
        or pr.coach_id is null
        or not exists (select 1 from public.coaching_links l
                       where l.coach_id = pr.coach_id and l.athlete_id = pr.athlete_id
                         and l.status = 'active')
      )
  );
$$;

notify pgrst, 'reload schema';

-- 언리미티드 핏 v25: 실제 1RM ↔ 예상 1RM 분리
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.
--  · 실제 1RM (kind = 'actual'): 실제로 1회 든 무게. 직접 입력·수정·삭제 가능
--      - 운동 기록에서 1회를 성공하면 자동으로 갱신
--  · 예상 1RM (kind = 'estimated'): 운동 기록(2~12회, RPE)으로 계산한 값. 자동으로만 쌓이고 수정·삭제 불가
--  · 무게 계산(%1RM)은 실제 1RM 우선, 없으면 예상 1RM

-- 1) 종류 칸 (처음 추가할 때만 기존 자동 기록을 '예상'으로 옮김)
do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'performance_records'
                   and column_name = 'kind') then
    alter table public.performance_records
      add column kind text not null default 'actual'
      check (kind in ('actual', 'estimated'));
    update public.performance_records set kind = 'estimated' where source = 'auto';
  end if;
end $$;

create index if not exists idx_perf_kind
  on public.performance_records (athlete_id, kind, lift_key, recorded_on desc);

-- 2) 직접 입력·수정·삭제는 실제 1RM만
drop policy if exists "perf: insert own" on public.performance_records;
create policy "perf: insert own" on public.performance_records
  for insert to authenticated
  with check (athlete_id = (select auth.uid()) and kind = 'actual' and source = 'manual');

drop policy if exists "perf: update own" on public.performance_records;
create policy "perf: update own" on public.performance_records
  for update to authenticated
  using (athlete_id = (select auth.uid()) and kind = 'actual')
  with check (athlete_id = (select auth.uid()) and kind = 'actual');

drop policy if exists "perf: delete own" on public.performance_records;
create policy "perf: delete own" on public.performance_records
  for delete to authenticated
  using (athlete_id = (select auth.uid()) and kind = 'actual');

-- 3) 운동 기록 → 1RM 자동 갱신 (1회 성공 = 실제, 2~12회 = 예상)
create or replace function public.on_log_update_perf()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_key text;
  v_lift_name text;
  v_kind text;
  v_val numeric;
  v_best numeric;
  v_today date := (now() at time zone 'Asia/Seoul')::date;
  v_auto_today uuid;
  v_coach uuid;
  v_label text;
  v_title text;
begin
  if not coalesce(new.done, true) or new.actual_weight is null or new.actual_reps is null
     or new.actual_weight <= 0 or new.actual_reps < 1 or new.actual_reps > 12 then
    return new;
  end if;

  begin
    -- 실제로 한 종목 이름 (종목을 바꿨으면 바꾼 이름)
    select coalesce(nullif(trim(n.actual_name), ''), e.name), pr.coach_id
      into v_name, v_coach
    from public.program_exercises e
    join public.program_days d on d.id = e.day_id
    join public.programs pr on pr.id = d.program_id
    left join public.exercise_notes n on n.exercise_id = e.id
    where e.id = new.exercise_id;

    v_key := public.lift_key_of(v_name);
    if v_key is not null then
      select t.name into v_lift_name from (values
        ('squat', '스쿼트'), ('bench', '벤치 프레스'), ('deadlift', '데드리프트'),
        ('ohp', '오버헤드 프레스'), ('pullup', '중량 풀업'), ('dip', '중량 딥스')) t(key, name)
      where t.key = v_key;
    else
      -- 애슬릿이 직접 추가한 종목과 이름이 같으면 그 종목으로
      select r.lift_name into v_lift_name
      from public.performance_records r
      where r.athlete_id = new.athlete_id and r.lift_key = 'custom'
        and lower(regexp_replace(r.lift_name, '\s', '', 'g')) = lower(regexp_replace(v_name, '\s', '', 'g'))
      limit 1;
      if v_lift_name is null then
        return new;
      end if;
      v_key := 'custom';
    end if;

    if new.actual_reps = 1 then
      -- 실제로 1회 든 무게 그대로
      v_kind := 'actual';
      v_val := new.actual_weight;
    else
      v_kind := 'estimated';
      v_val := public.estimate_1rm_rpe(new.actual_weight, new.actual_reps, new.actual_rpe);
    end if;
    if v_val is null or v_val > 1000 then
      return new;
    end if;

    select max(value_kg) into v_best
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key and kind = v_kind
      and (v_key <> 'custom' or lift_name = v_lift_name);

    if v_best is not null and v_val <= v_best then
      return new;
    end if;

    select id into v_auto_today
    from public.performance_records
    where athlete_id = new.athlete_id and lift_key = v_key and source = 'auto'
      and kind = v_kind and recorded_on = v_today
      and (v_key <> 'custom' or lift_name = v_lift_name)
    limit 1;

    if v_auto_today is not null then
      update public.performance_records set value_kg = v_val where id = v_auto_today;
    else
      insert into public.performance_records (athlete_id, lift_key, lift_name, value_kg, source, kind, recorded_on)
      values (new.athlete_id, v_key, v_lift_name, v_val, 'auto', v_kind, v_today);
    end if;

    if v_best is not null then
      if v_kind = 'actual' then
        v_title := '🎉 신기록!';
        v_label := v_lift_name || ' 1RM ' || trim_scale(v_best)::text || ' → '
          || trim_scale(v_val)::text || 'kg';
      else
        v_title := '📈 예상 1RM 상승';
        v_label := v_lift_name || ' 예상 1RM ' || trim_scale(v_best)::text || ' → '
          || trim_scale(v_val)::text || 'kg (' || trim_scale(new.actual_weight)::text
          || 'kg × ' || new.actual_reps || '회'
          || case when new.actual_rpe between 6 and 10 then ' @RPE ' || trim_scale(new.actual_rpe)::text else '' end
          || ')';
      end if;
      perform public.notify(new.athlete_id, 'record', 'athlete', v_title, v_label, 'perf', null);
      if v_coach is not null and v_coach <> new.athlete_id then
        perform public.notify(v_coach, 'record', 'coach',
          case when v_kind = 'actual' then '🎉 ' || public.profile_name(new.athlete_id) || '님 신기록'
               else '📈 ' || public.profile_name(new.athlete_id) || '님 예상 1RM 상승' end,
          v_label, 'perf', null);
      end if;
    end if;
  exception when others then
    -- 자동 갱신이 실패해도 운동 기록은 그대로 저장
    null;
  end;
  return new;
end;
$$;

notify pgrst, 'reload schema';

-- 언리미티드 핏 v26: 운동 영상 분석 (관절 스켈레톤 + 바 경로·속도)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.
--  · 앱: 영상에서 원판 가운데를 탭 → 분석 요청 (queued)
--  · 분석 서버(효근님 PC의 Python 워커): 대기 중인 요청을 하나씩 가져가 처리 → 결과 JSON 을 저장소에 올리고 done
--  · 앱: 결과를 받아 영상 위에 스켈레톤·바 경로를 겹쳐 그림 + 렙별 속도 표
--  · 워커는 service_role 키로만 접근 (앱에는 절대 넣지 않음)

create table if not exists public.video_analyses (
  id uuid primary key default gen_random_uuid(),
  video_id uuid not null unique references public.workout_videos (id) on delete cascade,
  requested_by uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'queued' check (status in ('queued', 'processing', 'done', 'failed')),
  bar_x real check (bar_x between 0 and 1),      -- 원판 가운데 (화면 비율 0~1)
  bar_y real check (bar_y between 0 and 1),
  bar_t_ms int not null default 0 check (bar_t_ms >= 0),  -- 탭한 순간 (영상 시간)
  plate_m real not null default 0.45 check (plate_m between 0.1 and 0.6), -- 원판 지름 (m)
  want_pose boolean not null default true,
  data_path text,           -- 프레임별 좌표 JSON (video-analyses 버킷)
  summary jsonb,            -- 렙별 속도 등 요약
  error text,
  attempts int not null default 0,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz
);
create index if not exists idx_video_analyses_queue on public.video_analyses (status, created_at);

alter table public.video_analyses enable row level security;

-- 영상을 볼 수 있는 사람만 분석 결과도 봄 (영상 읽기 규칙을 그대로 따름)
drop policy if exists "analyses: read" on public.video_analyses;
create policy "analyses: read" on public.video_analyses
  for select to authenticated
  using (exists (select 1 from public.workout_videos v where v.id = video_id));
-- 쓰기는 아래 함수로만 (직접 insert/update/delete 정책 없음)

-- 분석 요청 (다시 요청하면 새로 계산)
-- (v27 이후 다시 실행해도 겹치지 않게 새 모양 먼저 지움)
drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real);
create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true)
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
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true))
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean) to authenticated;

-- 워커: 대기 중인 요청 하나 가져가기 (여러 워커가 있어도 겹치지 않게)
drop function if exists public.claim_video_analysis();
-- 10분 넘게 처리 중이면 멈춘 것으로 보고 다시 가져감 (최대 3번)
create or replace function public.claim_video_analysis()
returns table (id uuid, video_id uuid, storage_path text, bar_x real, bar_y real,
               bar_t_ms int, plate_m real, want_pose boolean)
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
    select a.id, a.video_id, v.storage_path, a.bar_x, a.bar_y, a.bar_t_ms, a.plate_m, a.want_pose
    from public.video_analyses a join public.workout_videos v on v.id = a.video_id
    where a.id = v_id;
end;
$$;
revoke execute on function public.claim_video_analysis() from public, anon, authenticated;
grant execute on function public.claim_video_analysis() to service_role;

-- 워커: 결과 저장 / 실패 기록
create or replace function public.finish_video_analysis(
  p_id uuid, p_ok boolean, p_data_path text, p_summary jsonb, p_error text)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_req uuid;
  v_video uuid;
  v_coach uuid;
begin
  update public.video_analyses
     set status = case when p_ok then 'done' else 'failed' end,
         data_path = case when p_ok then p_data_path else data_path end,
         summary = case when p_ok then p_summary else summary end,
         error = case when p_ok then null else left(p_error, 500) end,
         finished_at = now()
   where id = p_id
   returning requested_by, video_id into v_req, v_video;
  if v_req is null then
    return;
  end if;
  select coach_id into v_coach from public.workout_videos where id = v_video;
  perform public.notify(
    v_req, 'analysis', case when v_req = v_coach then 'coach' else 'athlete' end,
    case when p_ok then '📊 영상 분석 완료' else '영상 분석 실패' end,
    case when p_ok then '스켈레톤과 바 경로·속도를 확인해 보세요.' else '원판이 잘 보이게 옆에서 찍은 영상으로 다시 시도해 주세요.' end,
    'video', v_video);
end;
$$;
revoke execute on function public.finish_video_analysis(uuid, boolean, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.finish_video_analysis(uuid, boolean, text, jsonb, text) to service_role;

-- 결과 파일 저장소 (비공개). 경로: <video_id>/analysis.json
insert into storage.buckets (id, name, public, file_size_limit)
values ('video-analyses', 'video-analyses', false, 20971520)
on conflict (id) do nothing;

drop policy if exists "video-analyses: read" on storage.objects;
create policy "video-analyses: read" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'video-analyses'
    and exists (select 1 from public.workout_videos v
                where v.id::text = (storage.foldername(name))[1])
  );
-- 올리기·지우기는 워커(service_role)만

notify pgrst, 'reload schema';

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

-- v28: 영상 분석 - 종목·카메라 방향 저장 + 속도 기반 훈련(VBT) 데이터
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

-- 종목(렙 기준·각도 종류가 달라짐)과 카메라 방향(옆일 때만 스켈레톤)
alter table public.video_analyses add column if not exists exercise text;
alter table public.video_analyses add column if not exists camera text;
alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in ('squat', 'bench', 'deadlift', 'other'));
alter table public.video_analyses drop constraint if exists video_analyses_camera_check;
alter table public.video_analyses add constraint video_analyses_camera_check
  check (camera is null or camera in ('side', 'diagonal', 'front', 'head'));

-- 분석 요청: p_exercise, p_camera 추가 (예전 모양은 지움)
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

-- 워커가 가져가는 값에 종목·카메라 추가
drop function if exists public.claim_video_analysis();
create or replace function public.claim_video_analysis()
returns table (id uuid, video_id uuid, storage_path text, bar_x real, bar_y real,
               bar_t_ms int, plate_m real, want_pose boolean, bar_r real,
               exercise text, camera text)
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
    select a.id, a.video_id, v.storage_path, a.bar_x, a.bar_y, a.bar_t_ms, a.plate_m, a.want_pose,
           a.bar_r, a.exercise, a.camera
    from public.video_analyses a join public.workout_videos v on v.id = a.video_id
    where a.id = v_id;
end;
$$;
revoke execute on function public.claim_video_analysis() from public, anon, authenticated;
grant execute on function public.claim_video_analysis() to service_role;

-- VBT: 이 영상과 같은 선수·같은 종목의 최근 90일 분석 결과 + 그 세트 무게
--  (부르는 사람 권한 그대로: 볼 수 있는 영상·기록만 나옴)
create or replace function public.velocity_points(p_video uuid)
returns table (video_id uuid, created_at timestamptz, weight numeric, reps jsonb, is_current boolean)
language sql stable
set search_path = ''
as $$
  with cur as (
    select v.athlete_id, a.exercise
    from public.workout_videos v
    join public.video_analyses a on a.video_id = v.id
    where v.id = p_video and a.exercise is not null
  )
  select v.id, v.created_at, l.actual_weight, a.summary -> 'reps', v.id = p_video
  from public.video_analyses a
  join public.workout_videos v on v.id = a.video_id
  join cur on v.athlete_id = cur.athlete_id and a.exercise = cur.exercise
  left join public.workout_logs l on l.exercise_id = v.exercise_id and l.set_no = v.set_no
  where a.status = 'done'
    and v.deleted_at is null
    and v.created_at > now() - interval '90 days'
  order by v.created_at;
$$;
revoke execute on function public.velocity_points(uuid) from public, anon;
grant execute on function public.velocity_points(uuid) to authenticated;

notify pgrst, 'reload schema';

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

-- v30: 영상 분석 종목 확장 (풀업·딥스·덤벨) + 추적할 곳(원판/덤벨/몸) + 속도 기준(원판/키/상대)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in (
    'squat', 'bench', 'deadlift', 'pullup', 'pullup_w', 'dip', 'dip_w',
    'db_bench', 'db_press', 'db_row', 'db_curl', 'other'));

-- 무엇을 따라갈지: plate 원판 / dumbbell 덤벨 / body 몸 부위(머리 등)
alter table public.video_analyses add column if not exists track text;
alter table public.video_analyses drop constraint if exists video_analyses_track_check;
alter table public.video_analyses add constraint video_analyses_track_check
  check (track is null or track in ('plate', 'dumbbell', 'body'));

-- 속도 자: plate 원판 지름 / height 선수 키(스켈레톤으로 환산) / relative 상대 속도(렙끼리 비교만)
alter table public.video_analyses add column if not exists scale text;
alter table public.video_analyses drop constraint if exists video_analyses_scale_check;
alter table public.video_analyses add constraint video_analyses_scale_check
  check (scale is null or scale in ('plate', 'height', 'relative'));

-- 원판 지름: 규격(45cm) 말고도 직접 입력 (10~60cm, 표에 이미 같은 범위 검사가 있어요)

drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real);
drop function if exists public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text);
create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true, p_bar_r real default null,
  p_exercise text default null, p_camera text default null,
  p_track text default null, p_scale text default null)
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
  if p_track is not null and p_track not in ('plate', 'dumbbell', 'body') then
    raise exception '추적할 곳을 다시 골라 주세요.';
  end if;
  if p_scale is not null and p_scale not in ('plate', 'height', 'relative') then
    raise exception '속도 기준을 다시 골라 주세요.';
  end if;
  if p_plate_m is not null and p_plate_m not between 0.1 and 0.6 then
    raise exception '원판 지름은 10~60cm 사이로 적어 주세요.';
  end if;
  if p_bar_r is not null and p_bar_r not between 0.005 and 0.5 then
    raise exception '원판 크기를 다시 표시해 주세요.';
  end if;
  if p_exercise is not null and p_exercise not in (
       'squat', 'bench', 'deadlift', 'pullup', 'pullup_w', 'dip', 'dip_w',
       'db_bench', 'db_press', 'db_row', 'db_curl', 'other') then
    raise exception '종목을 다시 골라 주세요.';
  end if;
  if p_camera is not null and p_camera not in ('side', 'diagonal', 'front', 'head') then
    raise exception '카메라 방향을 다시 골라 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose,
                                     bar_r, exercise, camera, track, scale)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true), p_bar_r, p_exercise, p_camera,
          p_track, p_scale)
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose, bar_r = excluded.bar_r,
        exercise = excluded.exercise, camera = excluded.camera,
        track = excluded.track, scale = excluded.scale,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) to authenticated;


revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) to authenticated;

-- 워커가 가져가는 값: 추적할 곳 · 속도 기준 · 선수 키
drop function if exists public.claim_video_analysis();
create or replace function public.claim_video_analysis()
returns table (id uuid, video_id uuid, storage_path text, bar_x real, bar_y real,
               bar_t_ms int, plate_m real, want_pose boolean, bar_r real,
               exercise text, camera text, track text, scale text, height_cm real)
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
    select a.id, a.video_id, v.storage_path, a.bar_x, a.bar_y, a.bar_t_ms, a.plate_m, a.want_pose,
           a.bar_r, a.exercise, a.camera, a.track, a.scale, b.height_cm::real
    from public.video_analyses a
    join public.workout_videos v on v.id = a.video_id
    left join public.athlete_body b on b.user_id = v.athlete_id
    where a.id = v_id;
end;
$$;
revoke execute on function public.claim_video_analysis() from public, anon, authenticated;
grant execute on function public.claim_video_analysis() to service_role;

notify pgrst, 'reload schema';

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

-- v34: 영상 분석 요청 함수를 최신 값으로 통째로 다시 만들기
--  v31~v33 중 일부를 건너뛰었어도 이것 하나로 맞춰져요.
--  종목: 스쿼트·벤치·데드·바벨·덤벨·케틀벨·맨몸·머신·기타 (+예전 값)
--  따라갈 곳: plate 원판 / auto 자동 / joint 관절 자동 / point 찍은 지점 (+예전 값)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_exercise_check;
alter table public.video_analyses add constraint video_analyses_exercise_check
  check (exercise is null or exercise in (
    'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine', 'other',
    'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl'));

alter table public.video_analyses drop constraint if exists video_analyses_track_check;
alter table public.video_analyses add constraint video_analyses_track_check
  check (track is null or track in ('plate', 'auto', 'point', 'joint', 'dumbbell', 'body'));

create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true, p_bar_r real default null,
  p_exercise text default null, p_camera text default null,
  p_track text default null, p_scale text default null)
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
  if p_track is not null and p_track not in ('plate', 'auto', 'point', 'joint', 'dumbbell', 'body') then
    raise exception '추적할 곳을 다시 골라 주세요.';
  end if;
  if p_scale is not null and p_scale not in ('plate', 'height', 'relative') then
    raise exception '속도 기준을 다시 골라 주세요.';
  end if;
  if p_plate_m is not null and p_plate_m not between 0.1 and 0.6 then
    raise exception '원판 지름은 10~60cm 사이로 적어 주세요.';
  end if;
  if p_bar_r is not null and p_bar_r not between 0.005 and 0.5 then
    raise exception '원판 크기를 다시 표시해 주세요.';
  end if;
  if p_exercise is not null and p_exercise not in (
       'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine',
       'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl', 'other') then
    raise exception '종목을 다시 골라 주세요.';
  end if;
  if p_camera is not null and p_camera not in ('side', 'diagonal', 'front', 'head') then
    raise exception '카메라 방향을 다시 골라 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose,
                                     bar_r, exercise, camera, track, scale)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true), p_bar_r, p_exercise, p_camera,
          p_track, p_scale)
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose, bar_r = excluded.bar_r,
        exercise = excluded.exercise, camera = excluded.camera,
        track = excluded.track, scale = excluded.scale,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) to authenticated;

notify pgrst, 'reload schema';

-- v35: 촬영 방향에 "후면(back)" 추가 (정면처럼 좌우 대칭이 정확해요)
-- 요청 함수를 통째로 다시 만들어요 (v34 내용 포함). 여러 번 실행해도 괜찮아요.

alter table public.video_analyses drop constraint if exists video_analyses_camera_check;
alter table public.video_analyses add constraint video_analyses_camera_check
  check (camera is null or camera in ('side', 'diagonal', 'front', 'back', 'head'));

create or replace function public.request_video_analysis(
  p_video uuid, p_bar_x real, p_bar_y real, p_bar_t_ms int default 0,
  p_plate_m real default 0.45, p_want_pose boolean default true, p_bar_r real default null,
  p_exercise text default null, p_camera text default null,
  p_track text default null, p_scale text default null)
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
  if p_track is not null and p_track not in ('plate', 'auto', 'point', 'joint', 'dumbbell', 'body') then
    raise exception '추적할 곳을 다시 골라 주세요.';
  end if;
  if p_scale is not null and p_scale not in ('plate', 'height', 'relative') then
    raise exception '속도 기준을 다시 골라 주세요.';
  end if;
  if p_plate_m is not null and p_plate_m not between 0.1 and 0.6 then
    raise exception '원판 지름은 10~60cm 사이로 적어 주세요.';
  end if;
  if p_bar_r is not null and p_bar_r not between 0.005 and 0.5 then
    raise exception '원판 크기를 다시 표시해 주세요.';
  end if;
  if p_exercise is not null and p_exercise not in (
       'squat', 'bench', 'deadlift', 'barbell', 'dumbbell', 'kettlebell', 'bodyweight', 'machine',
       'pullup', 'pullup_w', 'dip', 'dip_w', 'db_bench', 'db_press', 'db_row', 'db_curl', 'other') then
    raise exception '종목을 다시 골라 주세요.';
  end if;
  if p_camera is not null and p_camera not in ('side', 'diagonal', 'front', 'back', 'head') then
    raise exception '카메라 방향을 다시 골라 주세요.';
  end if;
  insert into public.video_analyses (video_id, requested_by, bar_x, bar_y, bar_t_ms, plate_m, want_pose,
                                     bar_r, exercise, camera, track, scale)
  values (p_video, v_me, p_bar_x, p_bar_y, greatest(coalesce(p_bar_t_ms, 0), 0),
          coalesce(p_plate_m, 0.45), coalesce(p_want_pose, true), p_bar_r, p_exercise, p_camera,
          p_track, p_scale)
  on conflict (video_id) do update
    set requested_by = excluded.requested_by, status = 'queued',
        bar_x = excluded.bar_x, bar_y = excluded.bar_y, bar_t_ms = excluded.bar_t_ms,
        plate_m = excluded.plate_m, want_pose = excluded.want_pose, bar_r = excluded.bar_r,
        exercise = excluded.exercise, camera = excluded.camera,
        track = excluded.track, scale = excluded.scale,
        error = null, attempts = 0, created_at = now(), started_at = null, finished_at = null
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) from public, anon;
grant execute on function public.request_video_analysis(uuid, real, real, int, real, boolean, real, text, text, text, text) to authenticated;

notify pgrst, 'reload schema';

-- v36: 프로그램 운동 지표 추가/삭제 (+/−)
--  program_exercises.metrics: 코치가 켠 추가 지표와 값, 숨긴 기본 칸
--    예) {"on": ["rir", "tempo"], "off": ["pct"], "rir": 2, "tempo": "3-1-1-0"}
--    추가 지표: rir 남은 횟수 · tempo 템포 · format AMRAP/EMOM/For Time · time_sec 시간 · rounds 라운드
--               distance_m 거리 · calories 칼로리 · height_cm 높이
--  exercise_notes.results: 애슬릿이 적은 종목 결과 (라운드·시간·거리·칼로리·높이)
-- setup_all.sql 에 포함되어 있어요. 여러 번 실행해도 괜찮아요.

alter table public.program_exercises add column if not exists metrics jsonb not null default '{}'::jsonb;
alter table public.program_exercises drop constraint if exists program_exercises_metrics_check;
alter table public.program_exercises add constraint program_exercises_metrics_check
  check (jsonb_typeof(metrics) = 'object' and length(metrics::text) <= 2000);

alter table public.exercise_notes add column if not exists results jsonb;
alter table public.exercise_notes drop constraint if exists exercise_notes_results_check;
alter table public.exercise_notes add constraint exercise_notes_results_check
  check (results is null or (jsonb_typeof(results) = 'object' and length(results::text) <= 1000));

notify pgrst, 'reload schema';
