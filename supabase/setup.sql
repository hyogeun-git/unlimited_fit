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
