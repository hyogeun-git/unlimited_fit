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
