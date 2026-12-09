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
