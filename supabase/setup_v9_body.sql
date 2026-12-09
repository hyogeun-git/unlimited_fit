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
