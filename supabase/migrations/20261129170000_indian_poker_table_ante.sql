-- 인디언 포커 테이블별 앤티 (ADR-0025)
--   앤티는 테이블 속성: 만든 사람이 10·20·50·100 중에 고르고(서버는 10~100 범위만 검사) 테이블이 닫힐 때까지 그대로.
--   기존 테이블과 기본값은 10. 판마다 min_raise 시작값 = 앤티, 봇 앤티·ip_ante·입장·broke 검사도 모두 t.ante.
--   ip_create(p_bots, p_ante)는 시그니처가 바뀌어 drop 후 재생성(p_ante 기본 10이라 옛 호출도 앤티 10 테이블이 됨).
--   옛 앱은 로비·테이블에서 앤티를 몰라 10으로 보이니 min_version을 올린다 (ADR-0010).

alter table public.ip_tables add column ante int not null default 10 check (ante between 10 and 100);

-- 컴퓨터 판단: 베팅 크기를 앤티 단위로 올림하고 상한은 앤티 20배(앤티 10이면 200칩 그대로)
create or replace function public.ip_decide(p_hand bigint, p_seat smallint, out action text, out amount bigint)
language plpgsql volatile security definer set search_path = public as $$
declare
  h ip_hands;
  s ip_hand_seats;
  a int;
  top smallint;
  win numeric;
  tie numeric;
  total numeric;
  p numeric;
  to_call bigint;
  pot bigint;
  need numeric;
  r float8 := random();
  size bigint;
begin
  select * into h from ip_hands where id = p_hand;
  select * into s from ip_hand_seats where hand_id = p_hand and seat = p_seat;
  select ante into a from ip_tables where id = h.table_id;

  select max(c.card) into top
  from ip_hand_seats o join ip_cards c on c.hand_id = o.hand_id and c.seat = o.seat
  where o.hand_id = p_hand and o.seat <> p_seat and not o.folded;

  select count(*) filter (where u > top), count(*) filter (where u = top), count(*)
    into win, tie, total
  from generate_series(1, 10) u
  where u not in (select card from ip_cards where hand_id = p_hand and seat <> p_seat);
  p := case when total = 0 then 0.5 else (win + tie / 2) / total end;

  to_call := h.current_bet - s.bet;
  select sum(put) into pot from ip_hand_seats where hand_id = p_hand;
  size := greatest(h.min_raise, least(20 * a, round(pot * (0.5 + random() * 0.5) / a) * a));

  if to_call = 0 then
    if (p >= 0.7 and r < 0.75) or (p < 0.3 and r < 0.12) then
      action := 'bet'; amount := size;
    else
      action := 'check';
    end if;
    return;
  end if;

  need := to_call::numeric / (pot + to_call);
  if h.raises < 3 and ((p >= 0.8 and r < 0.5) or (p < 0.3 and r < 0.05)) then
    action := 'raise'; amount := size;
  elsif p >= need + 0.05 and not (p < 0.6 and r < 0.08) then
    action := 'call';
  elsif r < 0.05 then
    action := 'call';
  else
    action := 'fold';
  end if;
end $$;

create or replace function public.ip_start_hand(p_table bigint, p_base timestamptz)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  t ip_tables;
  n int;
  hid bigint;
begin
  select * into t from ip_tables where id = p_table for update;
  if t.status <> 'open' then return false; end if;

  update ip_members mm set left_at = p_base, left_reason = 'broke'
  from players p
  where p.id = mm.player_id and mm.table_id = p_table and mm.left_at is null and p.chips < t.ante;

  if not exists (select 1 from ip_members where table_id = p_table and left_at is null) then
    update ip_tables set status = 'closed', closed_at = p_base where id = p_table;
    return false;
  end if;

  select coalesce(max(hand_no), 0) + 1 into n from ip_hands where table_id = p_table;
  insert into ip_hands (table_id, hand_no, phase, first_seat, started_at, ante_deadline, min_raise, suit)
  values (p_table, n, 'ante', ((n - 1) % t.capacity) + 1, p_base, p_base + interval '10 seconds', t.ante,
          (array['h', 'd', 's', 'c'])[1 + floor(random() * 4)::int])
  returning id into hid;

  insert into ip_hand_seats (hand_id, table_id, seat, bot_name, put)
  select hid, p_table, i, t.bot_names[i], t.ante
  from generate_series(1, t.capacity) i
  where not exists (select 1 from ip_members where table_id = p_table and seat = i and left_at is null);
  return true;
end $$;

create or replace function public.ip_close_ante(p_hand bigint, p_base timestamptz)
returns void
language plpgsql security definer set search_path = public as $$
declare
  h ip_hands;
  t ip_tables;
  deck smallint[];
begin
  select * into h from ip_hands where id = p_hand for update;
  if h.phase is distinct from 'ante' then return; end if;
  select * into t from ip_tables where id = h.table_id for update;

  update ip_members m set left_at = p_base, left_reason = 'no_ante'
  where m.table_id = h.table_id and m.left_at is null
    and not exists (select 1 from ip_hand_seats s where s.hand_id = p_hand and s.player_id = m.player_id);

  if not exists (select 1 from ip_hand_seats where hand_id = p_hand and player_id is not null) then
    delete from ip_hands where id = p_hand; -- 봇 앤티뿐인 판은 남기지 않는다 (판을 만들지 않은 것으로)
    update ip_tables set status = 'closed', closed_at = p_base where id = h.table_id and status = 'open';
    return;
  end if;

  insert into ip_hand_seats (hand_id, table_id, seat, bot_name, put)
  select p_hand, h.table_id, i, t.bot_names[i], t.ante
  from generate_series(1, t.capacity) i
  where not exists (select 1 from ip_hand_seats where hand_id = p_hand and seat = i);

  select array_agg(c::smallint order by random()) into deck from generate_series(1, 10) c;
  insert into ip_cards (hand_id, seat, card)
  select p_hand, seat, deck[seat] from ip_hand_seats where hand_id = p_hand;

  update ip_hands set phase = 'betting', dealt_at = p_base where id = p_hand;
  perform ip_next_turn(p_hand, p_base + interval '4 seconds');
end $$;

create or replace function public.ip_state(p_table bigint, p_me uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  t ip_tables;
  mm ip_members;
  member boolean;
  h ip_hands;
  my_seat smallint;
begin
  select * into t from ip_tables where id = p_table;
  if not found then raise exception 'no_table'; end if;
  select * into mm from ip_members where table_id = p_table and player_id = p_me order by id desc limit 1;
  member := mm.id is not null and mm.left_at is null;
  select * into h from ip_hands where table_id = p_table order by hand_no desc limit 1;
  if h.id is not null then
    select seat into my_seat from ip_hand_seats where hand_id = h.id and player_id = p_me;
  end if;

  return jsonb_build_object(
    'now', clock_timestamp(),
    'table', jsonb_build_object('id', t.id, 'capacity', t.capacity, 'ante', t.ante, 'status', t.status, 'closed_at', t.closed_at),
    'me', jsonb_build_object(
      'member', member,
      'seat', case when member then mm.seat end,
      'hand_seat', my_seat,
      'left_reason', case when member then null else mm.left_reason end),
    'members', coalesce((
      select jsonb_agg(jsonb_build_object('seat', x.seat, 'player_id', x.player_id, 'name', p.name) order by x.seat)
      from ip_members x join players p on p.id = x.player_id
      where x.table_id = p_table and x.left_at is null), '[]'::jsonb),
    'hand', case when h.id is null then null else jsonb_build_object(
      'id', h.id, 'hand_no', h.hand_no, 'phase', h.phase, 'first_seat', h.first_seat,
      'turn_seat', h.turn_seat, 'turn_no', h.turn_no, 'turn_started_at', h.turn_started_at, 'turn_deadline', h.turn_deadline,
      'current_bet', h.current_bet, 'min_raise', h.min_raise,
      'pot', coalesce((select sum(put) from ip_hand_seats where hand_id = h.id), 0),
      'started_at', h.started_at, 'ante_deadline', h.ante_deadline, 'dealt_at', h.dealt_at, 'suit', h.suit,
      'settled_at', h.settled_at, 'next_at', h.next_at) end,
    'seats', coalesce((
      select jsonb_agg(jsonb_build_object(
          'seat', s.seat, 'player_id', s.player_id, 'name', coalesce(p.name, s.bot_name), 'bot', s.player_id is null,
          'chips', p.chips, 'put', s.put, 'bet', s.bet, 'folded', s.folded, 'all_in', s.all_in,
          'last_action', s.last_action, 'last_amount', s.last_amount,
          'card', case when h.phase = 'done' or (member and s.seat is distinct from my_seat) then c.card end,
          'payout', s.payout, 'net', s.payout - s.put)
        order by s.seat)
      from ip_hand_seats s
      left join players p on p.id = s.player_id
      left join ip_cards c on c.hand_id = s.hand_id and c.seat = s.seat
      where s.hand_id = h.id), '[]'::jsonb));
end $$;

-- 로비: 줄마다 앤티
create or replace function public.ip_lobby()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  tid bigint;
begin
  if me is null then raise exception 'not_authenticated'; end if;
  for tid in select id from ip_tables where status = 'open' order by id loop
    perform pg_advisory_xact_lock(hashtext('ip:' || tid));
    perform ip_advance(tid, clock_timestamp());
  end loop;

  return jsonb_build_object(
    'now', clock_timestamp(),
    'my_table', (select table_id from ip_members where player_id = me and left_at is null),
    'tables', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', t.id, 'capacity', t.capacity, 'ante', t.ante, 'humans', x.humans, 'names', x.names,
          'hand_no', (select max(hand_no) from ip_hands where table_id = t.id))
        order by (x.humans >= t.capacity), t.id)
      from ip_tables t
      cross join lateral (
        select count(*)::int as humans, coalesce(jsonb_agg(p.name order by m.seat), '[]'::jsonb) as names
        from ip_members m join players p on p.id = m.player_id
        where m.table_id = t.id and m.left_at is null) x
      where t.status = 'open'), '[]'::jsonb));
end $$;

create or replace function public.ip_join(p_table bigint)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  t ip_tables;
  h ip_hands;
  free int;
begin
  if me is null then raise exception 'not_authenticated'; end if;
  perform pg_advisory_xact_lock(hashtext('ip:' || p_table));
  perform ip_advance(p_table, clock_timestamp());
  select * into t from ip_tables where id = p_table;
  if not found then raise exception 'no_table'; end if;
  if t.status <> 'open' then raise exception 'table_closed'; end if;

  if exists (select 1 from ip_members where table_id = p_table and player_id = me and left_at is null) then
    return ip_state(p_table, me);
  end if;
  if exists (select 1 from ip_members where player_id = me and left_at is null) then raise exception 'already_at_table'; end if;
  if not exists (select 1 from players where id = me and named) then raise exception 'not_named'; end if;
  if (select chips from players where id = me) < t.ante then raise exception 'insufficient_chips'; end if;

  select min(i) into free from generate_series(1, t.capacity) i
  where not exists (select 1 from ip_members where table_id = p_table and seat = i and left_at is null);
  if free is null then raise exception 'table_full'; end if;

  insert into ip_members (table_id, player_id, seat, joined_at) values (p_table, me, free, clock_timestamp());
  -- 앤티 단계: 그 자리 봇 앤티 행을 뺀다 (봇 칩은 무한이라 환불 없음)
  select * into h from ip_hands where table_id = p_table order by hand_no desc limit 1;
  if h.phase = 'ante' then
    delete from ip_hand_seats where hand_id = h.id and seat = free and player_id is null;
  end if;
  return ip_state(p_table, me);
exception
  when unique_violation then raise exception 'already_at_table';
end $$;

create or replace function public.ip_leave(p_table bigint)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  t_now timestamptz;
  t ip_tables;
  h ip_hands;
  s ip_hand_seats;
begin
  if me is null then raise exception 'not_authenticated'; end if;
  perform pg_advisory_xact_lock(hashtext('ip:' || p_table));
  t_now := clock_timestamp();
  perform ip_advance(p_table, t_now);

  update ip_members set left_at = t_now, left_reason = 'leave'
  where table_id = p_table and player_id = me and left_at is null;
  if not found then return ip_state(p_table, me); end if;

  select * into h from ip_hands where table_id = p_table order by hand_no desc limit 1;
  if h.phase = 'ante' then
    select * into s from ip_hand_seats where hand_id = h.id and player_id = me;
    if found then
      delete from ip_hand_seats where hand_id = h.id and seat = s.seat;
      update players set chips = chips + s.put where id = me;
      select * into t from ip_tables where id = p_table;
      insert into ip_hand_seats (hand_id, table_id, seat, bot_name, put)
      values (h.id, p_table, s.seat, t.bot_names[s.seat], t.ante);
    end if;
    if ip_ante_ready(h.id) then
      perform ip_close_ante(h.id, t_now);
    end if;
  elsif h.phase = 'betting' then
    select * into s from ip_hand_seats where hand_id = h.id and player_id = me;
    if found and not s.folded then
      update ip_hand_seats set folded = true, acted = true, last_action = 'leave', last_amount = 0
      where hand_id = h.id and seat = s.seat;
      if h.turn_seat = s.seat then
        perform ip_next_turn(h.id, t_now);
      elsif ip_should_end(h.id) then
        -- 차례 밖 이탈도 다음 차례와 같은 판정: 더 행동할 사람이 없으면 바로 공개
        perform ip_settle(h.id, t_now);
      end if;
    end if;
  end if;

  -- 사람이 아무도 없고 진행 중인 판도 없으면 바로 닫는다
  if not exists (select 1 from ip_members where table_id = p_table and left_at is null)
     and not exists (select 1 from ip_hands where table_id = p_table and phase <> 'done') then
    update ip_tables set status = 'closed', closed_at = t_now where id = p_table and status = 'open';
  end if;
  return ip_state(p_table, me);
end $$;

create or replace function public.ip_ante(p_table bigint, p_hand bigint)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  t ip_tables;
  me uuid := auth.uid();
  t_now timestamptz;
  h ip_hands;
  mm ip_members;
  left_chips bigint;
  code text;
begin
  if me is null then raise exception 'not_authenticated'; end if;
  perform pg_advisory_xact_lock(hashtext('ip:' || p_table));
  t_now := clock_timestamp();
  perform ip_advance(p_table, t_now);

  select * into t from ip_tables where id = p_table;
  select * into h from ip_hands where table_id = p_table order by hand_no desc limit 1;
  select * into mm from ip_members where table_id = p_table and player_id = me and left_at is null;

  if h.id is null or h.id is distinct from p_hand then
    code := 'stale_hand';
  elsif h.phase <> 'ante' then
    code := 'not_ante_phase';
  elsif mm.id is null then
    code := 'not_member';
  elsif exists (select 1 from ip_hand_seats where hand_id = h.id and player_id = me) then
    code := 'already_anted';
  else
    update players set chips = chips - t.ante where id = me and chips >= t.ante returning chips into left_chips;
    if left_chips is null then
      code := 'insufficient_chips';
    else
      delete from ip_hand_seats where hand_id = h.id and seat = mm.seat and player_id is null;
      insert into ip_hand_seats (hand_id, table_id, seat, player_id, put, all_in)
      values (h.id, p_table, mm.seat, me, t.ante, left_chips = 0);
      if ip_ante_ready(h.id) then
        perform ip_close_ante(h.id, t_now);
      end if;
    end if;
  end if;

  return ip_state(p_table, me) || jsonb_build_object('rejected', code);
end $$;

-- 테이블 만들기: 나 + 컴퓨터 1~3명, 앤티 10~100. 바로 첫 판
drop function public.ip_create(int);
create function public.ip_create(p_bots int, p_ante int default 10)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  names text[];
  tid bigint;
begin
  if me is null then raise exception 'not_authenticated'; end if;
  if p_bots is null or p_bots not between 1 and 3 then raise exception 'invalid_bots'; end if;
  if p_ante is null or p_ante not between 10 and 100 then raise exception 'invalid_ante'; end if;
  if not exists (select 1 from players where id = me and named) then raise exception 'not_named'; end if;
  if (select chips from players where id = me) < p_ante then raise exception 'insufficient_chips'; end if;
  if exists (select 1 from ip_members where player_id = me and left_at is null) then raise exception 'already_at_table'; end if;

  select array_agg(x order by random()) into names
  from unnest(array['빌드봇', '린트봇', '캐시봇', '커밋봇', '핫픽스봇', '디버그봇']) x;

  insert into ip_tables (capacity, ante, bot_names, created_by) values (p_bots + 1, p_ante, names[1:4], me) returning id into tid;
  perform pg_advisory_xact_lock(hashtext('ip:' || tid));
  insert into ip_members (table_id, player_id, seat) values (tid, me, 1);
  perform ip_start_hand(tid, clock_timestamp());
  return ip_state(tid, me);
exception
  when unique_violation then raise exception 'already_at_table';
end $$;

revoke execute on function public.ip_create(int, int) from public, anon;
grant  execute on function public.ip_create(int, int) to authenticated;

-- 옛 앱은 앤티를 10으로만 알아 로비·판돈 표시가 틀리니 안내를 띄운다 (ADR-0010)
update public.client_policy set min_version = '0.18.0';
