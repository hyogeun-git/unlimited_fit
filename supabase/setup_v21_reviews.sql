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
