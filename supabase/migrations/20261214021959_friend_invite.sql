create table public.invite_event (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false,
  inviter_reward integer not null default 10000 check (inviter_reward > 0),
  invitee_reward integer not null default 10000 check (invitee_reward > 0),
  ends_at timestamptz
);
insert into public.invite_event default values;

create table public.invite_codes (
  player_id uuid primary key references public.players(id) on delete cascade,
  code text not null unique check (code ~ '^[A-F0-9]{12}$')
);

create table public.invite_claims (
  invitee_id uuid primary key references public.players(id) on delete cascade,
  -- 초대한 회원이 탈퇴해도 입력한 계정의 기록과 지급액을 보존한다.
  inviter_id uuid not null check (inviter_id <> invitee_id),
  entered_at timestamptz not null default now(),
  paid_at timestamptz,
  inviter_reward integer,
  invitee_reward integer,
  check (
    (paid_at is null and inviter_reward is null and invitee_reward is null)
    or (paid_at is not null and inviter_reward is not null and invitee_reward is not null
      and inviter_reward > 0 and invitee_reward > 0)
  )
);
create index invite_claims_paid_inviter_idx on public.invite_claims (inviter_id) where paid_at is not null;

alter table public.invite_event enable row level security;
alter table public.invite_codes enable row level security;
alter table public.invite_claims enable row level security;
revoke all on public.invite_event, public.invite_codes, public.invite_claims from public, anon, authenticated;

-- 호출자는 받는 계정의 트랜잭션 잠금을 잡는다. 닉네임과 입력 요청이 엇갈려도 한 번만 지급한다.
create function public.settle_invite(p_invitee uuid)
returns void language plpgsql set search_path = '' as $$
declare
  sender uuid;
  event public.invite_event;
  paid_time timestamptz;
begin
  select inviter_id into sender from public.invite_claims
    where invitee_id = p_invitee and paid_at is null;
  if not found then return; end if;
  if not exists (select 1 from public.players where id = p_invitee and named) then return; end if;

  select * into event from public.invite_event where singleton for share;
  -- 서로의 코드를 입력하는 경우에도 설정을 먼저, 두 지갑은 같은 순서로 잠근다.
  perform 1 from public.players where id in (sender, p_invitee) order by id for no key update;
  if not exists (select 1 from public.players where id = sender) then return; end if;

  paid_time := clock_timestamp();
  if event.enabled is not true or paid_time >= event.ends_at then return; end if;

  update public.invite_claims
  set paid_at = paid_time, inviter_reward = event.inviter_reward, invitee_reward = event.invitee_reward
  where invitee_id = p_invitee;

  update public.players
  set chips = chips + case when id = sender then event.inviter_reward else event.invitee_reward end
  where id in (sender, p_invitee);
end $$;

create function public.invite_status()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  event public.invite_event;
  active boolean;
  has_name boolean;
  own_code text;
  claim public.invite_claims;
  invited_count bigint;
  earned_reward bigint;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select named into has_name from public.players where id = uid;
  if not found then raise exception 'no_player'; end if;
  select * into event from public.invite_event where singleton;
  active := coalesce(event.enabled and (event.ends_at is null or clock_timestamp() < event.ends_at), false);

  if active and has_name then
    -- 이벤트가 꺼진 동안 닉네임을 정한 회원은 다시 열렸을 때 지급한다.
    if exists (select 1 from public.invite_claims where invitee_id = uid and paid_at is null) then
      perform pg_advisory_xact_lock(hashtextextended('invite:' || uid::text, 0));
      perform public.settle_invite(uid);
    end if;

    loop
      select code into own_code from public.invite_codes where player_id = uid;
      exit when found;
      insert into public.invite_codes (player_id, code)
      values (uid, upper(left(replace(gen_random_uuid()::text, '-', ''), 12)))
      on conflict do nothing;
    end loop;
  end if;

  select * into claim from public.invite_claims where invitee_id = uid;
  select count(*), coalesce(sum(c.inviter_reward), 0) into invited_count, earned_reward
  from public.invite_claims c where c.inviter_id = uid and c.paid_at is not null;

  return jsonb_build_object(
    'active', active,
    'code', own_code,
    'inviter_reward', event.inviter_reward,
    'invitee_reward', event.invitee_reward,
    'ends_at', event.ends_at,
    'status', case
      when claim.paid_at is not null then 'paid'
      when claim.invitee_id is null then 'none'
      when exists (select 1 from public.players where id = claim.inviter_id) then 'pending'
      else 'unavailable'
    end,
    'invited_count', invited_count,
    'earned_reward', earned_reward,
    'received_reward', coalesce(claim.invitee_reward, 0)
  );
end $$;

create function public.redeem_invite(p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sender uuid;
  event public.invite_event;
  wallet public.players;
  paid boolean;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  perform pg_advisory_xact_lock(hashtextextended('invite:' || uid::text, 0));
  if not exists (select 1 from public.players where id = uid) then raise exception 'no_player'; end if;

  select * into event from public.invite_event where singleton for share;
  if event.enabled is not true or clock_timestamp() >= event.ends_at then
    raise exception 'invite_unavailable';
  end if;
  if exists (select 1 from public.invite_claims where invitee_id = uid) then
    raise exception 'invite_already_used';
  end if;
  select player_id into sender from public.invite_codes where code = upper(btrim(p_code));
  if not found then raise exception 'invalid_invite_code'; end if;
  if sender = uid then raise exception 'self_invite'; end if;

  perform 1 from public.players where id in (sender, uid) order by id for no key update;
  if not exists (select 1 from public.players where id = sender) then raise exception 'invalid_invite_code'; end if;
  if clock_timestamp() >= event.ends_at then raise exception 'invite_unavailable'; end if;
  insert into public.invite_claims (invitee_id, inviter_id) values (uid, sender);
  perform public.settle_invite(uid);
  select paid_at is not null into paid from public.invite_claims where invitee_id = uid;
  select * into wallet from public.players where id = uid;
  return jsonb_build_object('status', case when paid then 'paid' else 'pending' end, 'player', to_jsonb(wallet));
end $$;

-- 기존 호출자와 반환 타입을 유지하고, 닉네임 설정과 지급을 한 트랜잭션에 넣는다.
create or replace function public.set_nickname(p_name text)
returns public.players
language plpgsql security definer set search_path = '' as $$
declare
  v text := btrim(coalesce(p_name, ''));
  uid uuid := auth.uid();
  sender uuid;
  me public.players;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  if char_length(v) not between 1 and 12 or v ~ '[[:cntrl:]]' then
    raise exception 'invalid_nickname';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('invite:' || uid::text, 0));
  select inviter_id into sender from public.invite_claims where invitee_id = uid and paid_at is null;
  if found then
    perform 1 from public.invite_event where singleton for share;
    perform 1 from public.players where id in (sender, uid) order by id for no key update;
  end if;

  begin
    update public.players set name = v, named = true where id = uid returning * into me;
  exception when unique_violation then
    raise exception 'nickname_taken';
  end;
  if me.id is null then raise exception 'no_player'; end if;
  perform public.settle_invite(uid);
  select * into me from public.players where id = uid;
  return me;
end $$;

revoke all on function public.settle_invite(uuid), public.invite_status(), public.redeem_invite(text)
  from public, anon, authenticated;
grant execute on function public.invite_status(), public.redeem_invite(text) to authenticated;
