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
