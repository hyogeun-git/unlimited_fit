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
