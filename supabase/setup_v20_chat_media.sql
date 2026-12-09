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
