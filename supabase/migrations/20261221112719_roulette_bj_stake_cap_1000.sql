-- 미니 룰렛·블랙잭 일반 칩 베팅 상한을 슬롯과 같은 1,000칩으로 맞춘다 (앱에서 1~1,000칩을 직접 입력할 수 있게 된다).
-- 블랙잭: 한 판 1~200 → 1~1,000. 더블다운은 같은 금액을 한 번 더 걸어 최대 2,000칩.
-- 룰렛: 그동안 상한이 없었다. 한 번 거는 칩(칸을 한 번 누름)을 1~1,000으로 막는다. 같은 칸에 또 걸면 더해지는 건 그대로.
-- 황금 칩은 늘 100 (p_amount 무시). 시그니처가 같아 create or replace로 권한(grant)이 그대로 유지된다.
-- 옛 앱은 룰렛 100칩·블랙잭 200칩 이하만 보내서 영향이 없다 (min_version 올리지 않음).

create or replace function public.bj_bet(p_room text, p_amount bigint, p_golden boolean default false)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  r bj_rounds;
  amount bigint := case when p_golden then 100 else p_amount end;
  free int;
begin
  if me is null then raise exception 'not_authenticated'; end if;
  if amount is null or amount not between 1 and 1000 then raise exception 'invalid_amount'; end if;
  if not exists (select 1 from players where id = me and named) then raise exception 'not_named'; end if;

  perform bj_tick(p_room);
  select * into r from bj_rounds where room_code = p_room order by id desc limit 1;

  if not found or r.phase = 'done' then
    insert into rooms (code) values (p_room) on conflict do nothing;
    -- 직전 판 결과 연출이 끝난 뒤부터 10초
    insert into bj_rounds (room_code, bet_closes_at)
    values (p_room, greatest(now(), coalesce(r.next_at, now())) + interval '10 seconds')
    returning * into r;
  elsif r.phase <> 'betting' then
    raise exception 'betting_closed';
  end if;

  if exists (select 1 from bj_seats where round_id = r.id and player_id = me) then raise exception 'already_bet'; end if;
  select min(i) into free from generate_series(1, 4) i
  where not exists (select 1 from bj_seats where round_id = r.id and seat = i);
  if free is null then raise exception 'table_full'; end if;

  if p_golden then
    update players set golden_chips = golden_chips - 1
    where id = me and golden_chips > 0 and golden_until > now();
    if not found then raise exception 'no_golden'; end if;
  else
    update players set chips = chips - amount where id = me and chips >= amount;
    if not found then raise exception 'insufficient_chips'; end if;
  end if;

  insert into bj_seats (round_id, room_code, seat, player_id, amount, golden)
  values (r.id, p_room, free, me, amount, p_golden);
  return bj_state(p_room);
exception
  when unique_violation then raise exception 'already_bet';
end $$;

create or replace function public.roulette_bet(p_room text, p_spot text, p_amount bigint, p_golden boolean default false)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  r roulette_rounds;
  amount bigint := case when p_golden then 100 else p_amount end;
begin
  if me is null then raise exception 'not_authenticated'; end if;
  if amount is null or amount not between 1 and 1000 then raise exception 'invalid_amount'; end if;
  if p_spot is null or p_spot !~ '^(n([1-9]|1[0-2])|red|black|odd|even|low|high)$' then raise exception 'invalid_spot'; end if;
  if p_golden and p_spot not in ('red', 'black', 'odd', 'even', 'low', 'high') then raise exception 'golden_outside_only'; end if;
  if not exists (select 1 from players where id = me and named) then raise exception 'not_named'; end if;

  perform roulette_tick(p_room);
  select * into r from roulette_rounds where room_code = p_room order by id desc limit 1;

  if not found or (r.settled_at is not null and now() >= r.next_at) then
    insert into rooms (code) values (p_room) on conflict do nothing;
    insert into roulette_rounds (room_code, bet_closes_at, next_at)
    values (p_room, now() + interval '12 seconds', now() + interval '22 seconds')
    returning * into r;
  elsif r.settled_at is not null or now() >= r.bet_closes_at then
    raise exception 'betting_closed';
  end if;

  if p_golden then
    update players set golden_chips = golden_chips - 1
    where id = me and golden_chips > 0 and golden_until > now();
    if not found then raise exception 'no_golden'; end if;
  else
    update players set chips = chips - amount where id = me and chips >= amount;
    if not found then raise exception 'insufficient_chips'; end if;
  end if;

  insert into roulette_bets (round_id, room_code, player_id, spot, amount, golden)
  values (r.id, p_room, me, p_spot, amount, p_golden)
  on conflict (round_id, player_id, spot, golden) do update set amount = roulette_bets.amount + excluded.amount;
  return roulette_state(p_room);
end $$;
