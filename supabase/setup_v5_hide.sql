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
