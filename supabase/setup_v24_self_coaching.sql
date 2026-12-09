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
