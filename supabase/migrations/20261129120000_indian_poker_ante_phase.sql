-- 인디언 포커 개편: 직접 내는 앤티 단계 (ADR-0024, docs/chip-economy.md)
--
-- 판 흐름: ante(최대 10초) → betting(딜 4초 뒤 차례) → done(결과 6초) → 다음 판 ante.
--   ante: 판 행을 먼저 만든다. 봇 자리는 그때 앤티 10을 낸 ip_hand_seats로 들어가고, 사람은 ip_ante로 10칩을 내며
--         그때 자리 행이 생긴다. 앉은 사람이 모두 내면 그 자리에서 마감, 아니면 ante_deadline에 마감.
--   마감: 안 낸 사람은 자리에서 일어남(no_ante). 앤티 낸 사람이 없으면 판을 지우고 테이블을 닫는다.
--         아니면 빈 자리를 봇으로 채우고 카드 1~10 한 벌을 섞어 한 장씩, dealt_at = 마감 시각, 첫 차례는 + 4초.
-- 시간: 사람 차례 11 → 20초, 봇 고민 1~5 → 2~5초, 딜 2 → 4초, 결과 5 → 6초.
-- 잠수: 연속 시간 초과 퇴장(away)은 없앤다. 시간 초과는 자동 폴드만, 다음 앤티를 안 내면 일어난다.
--       ip_members.timeouts 열은 남기되 쓰지 않는다 (마이그레이션은 추가만).
-- 입장: 앤티 단계에 들어오면 그 자리 봇은 이번 판에서 바로 빠지고(봇 칩은 무한이라 환불 없음) 앤티를 낼 수 있다.
--       딜 이후면 다음 판 앤티 단계를 기다린다.
-- 앤티 단계에 일어나면: 낸 앤티는 돌려주고(카드가 아직 없다) 그 자리는 다시 봇.
-- 옛 앱은 ip_ante를 부르지 않아 판마다 일어나게 되므로 min_version을 올린다 (ADR-0010).

-- ============================================================
-- 테이블
-- ============================================================
alter table public.ip_hands drop constraint ip_hands_phase_check;
alter table public.ip_hands add constraint ip_hands_phase_check check (phase in ('ante', 'betting', 'done'));
alter table public.ip_hands alter column phase set default 'ante';
alter table public.ip_hands
  add column ante_deadline timestamptz, -- 앤티 마감 (started_at + 10초). 모두 내면 그 전에 딜
  add column dealt_at      timestamptz, -- 앤티가 끝나고 카드를 나눈 시각 = 딜 연출 시작. 첫 차례는 + 4초
  add column suit          text not null default 'h' check (suit in ('h', 'd', 's', 'c')); -- 화면용 문양, 승패와 무관
-- 개편 전 판은 판 시작과 함께 나눴다
update public.ip_hands set dealt_at = started_at where dealt_at is null;

alter table public.ip_members drop constraint ip_members_left_reason_check;
alter table public.ip_members add constraint ip_members_left_reason_check
  check (left_reason in ('leave', 'no_ante', 'away', 'broke')); -- away는 지난 규칙 (기록에만 남음)
comment on column public.ip_members.timeouts is '쓰지 않음 (ADR-0024에서 연속 시간 초과 퇴장을 없앰)';

-- ============================================================
-- 진행 (내부용). p_base = 이 일이 일어난 시각 (마감에서 이어 계산)
-- ============================================================

-- 판 정산 (사이드팟 규칙은 ADR-0023 그대로). 결과 6초 뒤 다음 판 앤티 단계
create or replace function public.ip_settle(p_hand bigint, p_base timestamptz)
returns void
language plpgsql security definer set search_path = public as $$
declare
  h ip_hands;
  cap smallint;
  lmax bigint;
  lv bigint;
  prev bigint := 0;
  slice bigint;
  best smallint;
  winners smallint[];
  n int;
begin
  select * into h from ip_hands where id = p_hand for update;
  if h.phase <> 'betting' then return; end if;
  select capacity into cap from ip_tables where id = h.table_id;

  select max(put) into lmax from ip_hand_seats where hand_id = p_hand and not folded;
  -- 자격자가 없는 레벨(lmax 위)의 칩은 그 레벨에 낸 사람에게 각자 낸 만큼 환불
  update ip_hand_seats set payout = put - least(put, lmax) where hand_id = p_hand;

  for lv in select distinct put from ip_hand_seats where hand_id = p_hand and not folded order by put loop
    select sum(least(put, lv) - least(put, prev)) into slice from ip_hand_seats where hand_id = p_hand;
    select max(c.card) into best
    from ip_hand_seats s join ip_cards c on c.hand_id = s.hand_id and c.seat = s.seat
    where s.hand_id = p_hand and not s.folded and s.put >= lv;
    select array_agg(s.seat order by ((s.seat - h.first_seat) % cap + cap) % cap) into winners
    from ip_hand_seats s join ip_cards c on c.hand_id = s.hand_id and c.seat = s.seat
    where s.hand_id = p_hand and not s.folded and s.put >= lv and c.card = best;
    n := cardinality(winners);
    update ip_hand_seats
    set payout = payout + slice / n + case when array_position(winners, seat) <= slice % n then 1 else 0 end
    where hand_id = p_hand and seat = any(winners);
    prev := lv;
  end loop;

  update players p set chips = p.chips + s.payout
  from ip_hand_seats s
  where s.hand_id = p_hand and s.player_id = p.id and s.payout > 0;

  update ip_hands
  set phase = 'done', turn_seat = null, turn_started_at = null, turn_deadline = null, turn_no = turn_no + 1,
      settled_at = p_base, next_at = p_base + interval '6 seconds'
  where id = p_hand;

  -- 사람이 아무도 없으면 바로 닫는다 (결과 6초 동안 입장·다음 판이 없다)
  if not exists (select 1 from ip_members where table_id = h.table_id and left_at is null) then
    update ip_tables set status = 'closed', closed_at = p_base where id = h.table_id and status = 'open';
  end if;
end $$;

-- 다음 차례. 사람 20초, 봇 2~5초
create or replace function public.ip_next_turn(p_hand bigint, p_base timestamptz)
returns void
language plpgsql security definer set search_path = public as $$
declare
  h ip_hands;
  cap smallint;
  start smallint;
  nxt ip_hand_seats;
begin
  select * into h from ip_hands where id = p_hand for update;
  if h.phase <> 'betting' then return; end if;
  select capacity into cap from ip_tables where id = h.table_id;

  if ip_should_end(p_hand) then
    perform ip_settle(p_hand, p_base);
    return;
  end if;

  start := case when h.turn_seat is null then h.first_seat else h.turn_seat % cap + 1 end;
  select * into nxt from ip_hand_seats
  where hand_id = p_hand and not folded and not all_in and (not acted or bet < h.current_bet)
  order by ((seat - start) % cap + cap) % cap
  limit 1;

  if not found then
    perform ip_settle(p_hand, p_base);
    return;
  end if;

  update ip_hands
  set turn_seat = nxt.seat, turn_started_at = p_base, turn_no = turn_no + 1,
      turn_deadline = p_base + case when nxt.player_id is null
                                    then (2 + random() * 3) * interval '1 second'
                                    else interval '20 seconds' end
  where id = p_hand;
end $$;

-- 차례인 자리의 행동 하나 (규칙은 ADR-0023 그대로). 연속 시간 초과 수는 더 세지 않는다
create or replace function public.ip_apply(p_hand bigint, p_seat smallint, p_action text, p_amount bigint, p_base timestamptz)
returns void
language plpgsql security definer set search_path = public as $$
declare
  h ip_hands;
  s ip_hand_seats;
  stack bigint;
  to_call bigint;
  pay bigint := 0;
  newbet bigint;
begin
  select * into h from ip_hands where id = p_hand for update;
  if h.phase <> 'betting' or h.turn_seat is distinct from p_seat then raise exception 'not_your_turn'; end if;
  select * into s from ip_hand_seats where hand_id = p_hand and seat = p_seat for update;
  to_call := h.current_bet - s.bet;
  if s.player_id is null then
    stack := 1000000000000; -- 봇은 칩이 무한
  else
    select chips into stack from players where id = s.player_id for update;
  end if;

  if p_action in ('fold', 'timeout') then
    update ip_hand_seats set folded = true, acted = true, last_action = p_action, last_amount = 0
    where hand_id = p_hand and seat = p_seat;
    perform ip_next_turn(p_hand, p_base);
    return;
  elsif p_action = 'check' then
    if to_call <> 0 then raise exception 'cannot_check'; end if;
  elsif p_action = 'call' then
    if to_call <= 0 then raise exception 'nothing_to_call'; end if;
    pay := least(to_call, stack);
  elsif p_action in ('bet', 'raise') then
    if p_action = 'bet' and h.current_bet <> 0 then raise exception 'cannot_bet'; end if;
    if p_action = 'raise' and h.current_bet = 0 then raise exception 'cannot_raise'; end if;
    if p_amount is null or p_amount <= 0 then raise exception 'invalid_amount'; end if;
    pay := to_call + p_amount;
    if pay >= stack then
      pay := stack; -- 올인
    elsif p_amount < h.min_raise then
      raise exception 'raise_too_small';
    end if;
  else
    raise exception 'invalid_action';
  end if;

  if pay > 0 and s.player_id is not null then
    update players set chips = chips - pay where id = s.player_id and chips >= pay;
    if not found then raise exception 'insufficient_chips'; end if;
  end if;

  newbet := s.bet + pay;
  update ip_hand_seats
  set bet = newbet, put = put + pay, acted = true, last_action = p_action, last_amount = pay,
      all_in = all_in or (player_id is not null and pay > 0 and pay = stack)
  where hand_id = p_hand and seat = p_seat;

  if newbet > h.current_bet then
    -- 올린 폭이 직전 폭보다 작은 올인이면 최소 폭은 그대로. 올렸으면 다른 자리는 다시 행동해야 한다
    update ip_hands
    set current_bet = newbet, min_raise = greatest(min_raise, newbet - h.current_bet), raises = raises + 1
    where id = p_hand;
    update ip_hand_seats set acted = false
    where hand_id = p_hand and seat <> p_seat and not folded and not all_in;
  end if;

  perform ip_next_turn(p_hand, p_base);
end $$;

-- 새 판 = 앤티 단계 열기. 앤티(10)보다 적은 사람은 자리에서 뺀다(broke). 사람이 아무도 없으면 테이블을 닫고 false.
-- 사람이 없는 자리는 봇이 바로 앤티 10을 낸다. 사람은 ip_ante로 직접 낸다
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
  where p.id = mm.player_id and mm.table_id = p_table and mm.left_at is null and p.chips < 10;

  if not exists (select 1 from ip_members where table_id = p_table and left_at is null) then
    update ip_tables set status = 'closed', closed_at = p_base where id = p_table;
    return false;
  end if;

  select coalesce(max(hand_no), 0) + 1 into n from ip_hands where table_id = p_table;
  insert into ip_hands (table_id, hand_no, phase, first_seat, started_at, ante_deadline, suit)
  values (p_table, n, 'ante', ((n - 1) % t.capacity) + 1, p_base, p_base + interval '10 seconds',
          (array['h', 'd', 's', 'c'])[1 + floor(random() * 4)::int])
  returning id into hid;

  insert into ip_hand_seats (hand_id, table_id, seat, bot_name, put)
  select hid, p_table, i, t.bot_names[i], 10
  from generate_series(1, t.capacity) i
  where not exists (select 1 from ip_members where table_id = p_table and seat = i and left_at is null);
  return true;
end $$;

-- 앉은 사람이 모두 앤티를 냈는지 (사람이 없으면 true → 마감하면 판이 지워지고 닫힌다)
create function public.ip_ante_ready(p_hand bigint)
returns boolean
language sql stable security definer set search_path = public as $$
  select not exists (
    select 1 from ip_members m join ip_hands h on h.table_id = m.table_id
    where h.id = p_hand and m.left_at is null
      and not exists (select 1 from ip_hand_seats s where s.hand_id = p_hand and s.player_id = m.player_id))
$$;

-- 앤티 마감. 안 낸 사람은 일어난다(no_ante). 앤티 낸 사람이 없으면 판을 지우고 테이블을 닫는다.
-- 아니면 빈 자리를 봇으로 채우고 카드를 나눈다. 첫 차례는 딜 연출 4초 뒤 (그 전엔 ip_action이 not_started)
create function public.ip_close_ante(p_hand bigint, p_base timestamptz)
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
  select p_hand, h.table_id, i, t.bot_names[i], 10
  from generate_series(1, t.capacity) i
  where not exists (select 1 from ip_hand_seats where hand_id = p_hand and seat = i);

  select array_agg(c::smallint order by random()) into deck from generate_series(1, 10) c;
  insert into ip_cards (hand_id, seat, card)
  select p_hand, seat, deck[seat] from ip_hand_seats where hand_id = p_hand;

  update ip_hands set phase = 'betting', dealt_at = p_base where id = p_hand;
  perform ip_next_turn(p_hand, p_base + interval '4 seconds');
end $$;

-- 마감이 지난 일을 순서대로 처리한다: 앤티 마감, 시간 초과 폴드, 봇 행동, 다음 판. 밀려 있으면 끝까지 따라잡는다
create or replace function public.ip_advance(p_table bigint, p_now timestamptz)
returns void
language plpgsql security definer set search_path = public as $$
declare
  st text;
  h ip_hands;
  s ip_hand_seats;
  d record;
  steps int := 0;
begin
  loop
    exit when steps >= 200;
    steps := steps + 1;
    select status into st from ip_tables where id = p_table;
    exit when st is distinct from 'open';
    select * into h from ip_hands where table_id = p_table order by hand_no desc limit 1;

    if not found then
      exit when not ip_start_hand(p_table, p_now);
    elsif h.phase = 'done' then
      exit when p_now < h.next_at;
      exit when not ip_start_hand(p_table, h.next_at);
    elsif h.phase = 'ante' then
      if p_now >= h.ante_deadline then
        perform ip_close_ante(h.id, h.ante_deadline);
      elsif ip_ante_ready(h.id) then
        perform ip_close_ante(h.id, p_now);
      else
        exit;
      end if;
    elsif p_now >= h.turn_deadline then
      select * into s from ip_hand_seats where hand_id = h.id and seat = h.turn_seat;
      if s.player_id is null then
        select * into d from ip_decide(h.id, h.turn_seat);
        perform ip_apply(h.id, h.turn_seat, d.action, d.amount, h.turn_deadline);
      else
        perform ip_apply(h.id, h.turn_seat, 'timeout', null, h.turn_deadline);
      end if;
    else
      exit;
    end if;
  end loop;
end $$;

-- 화면에 필요한 전부. 카드 가림은 ADR-0023 그대로:
--   부른 사람이 이 판에 앉은 자리 = 늘 가림, 테이블에 앉지 않은 사람 = 전부 가림, 끝난 판 = 전부 공개.
-- 앤티 단계의 seats는 앤티를 낸 사람과 봇뿐이고 카드가 없다. me.hand_seat는 앤티를 내기 전엔 null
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
    'table', jsonb_build_object('id', t.id, 'capacity', t.capacity, 'status', t.status, 'closed_at', t.closed_at),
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

-- ============================================================
-- RPC
-- ============================================================

-- 열린 테이블에 앉는다. 앤티 단계면 그 자리 봇은 이번 판에서 바로 빠지고 앤티를 낼 수 있다.
-- 딜 이후면 다음 판 앤티 단계부터. 이미 앉아 있으면 그대로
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
  if (select chips from players where id = me) < 10 then raise exception 'insufficient_chips'; end if;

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

-- 일어나기. 앤티 단계면 낸 앤티를 돌려주고 그 자리는 다시 봇(남은 사람이 모두 냈으면 바로 딜).
-- 진행 중인 판이면 그 자리는 폴드(낸 칩은 판돈에 남음). 사람이 다 나가면 판이 끝나는 대로 닫힌다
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
      values (h.id, p_table, s.seat, t.bot_names[s.seat], 10);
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

-- 이번 판 앤티 10칩. p_hand는 보고 있는 앤티 단계 판(ip_state의 hand.id).
-- 먼저 밀린 일(앤티 마감 등)을 처리하고, 안 되면 예외 대신 최신 상태에 rejected 코드를 붙여 돌려준다:
--   stale_hand(지난 판·지워진 판) / not_ante_phase(이미 딜) / not_member(앉아 있지 않음) / already_anted / insufficient_chips
-- 앉은 사람이 모두 내면 이 호출의 시각(잠금 뒤 clock_timestamp)에 바로 마감하고 카드를 나눈다
create function public.ip_ante(p_table bigint, p_hand bigint)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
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
    update players set chips = chips - 10 where id = me and chips >= 10 returning chips into left_chips;
    if left_chips is null then
      code := 'insufficient_chips';
    else
      delete from ip_hand_seats where hand_id = h.id and seat = mm.seat and player_id is null;
      insert into ip_hand_seats (hand_id, table_id, seat, player_id, put, all_in)
      values (h.id, p_table, mm.seat, me, 10, left_chips = 0);
      if ip_ante_ready(h.id) then
        perform ip_close_ante(h.id, t_now);
      end if;
    end if;
  end if;

  return ip_state(p_table, me) || jsonb_build_object('rejected', code);
end $$;

-- ============================================================
-- 권한: 클라이언트는 ip_lobby · ip_create · ip_join · ip_leave · ip_tick · ip_ante · ip_action만.
-- create or replace한 함수는 시그니처가 같아 기존 권한이 그대로다
-- ============================================================
revoke execute on function public.ip_ante_ready(bigint)               from public, anon, authenticated;
revoke execute on function public.ip_close_ante(bigint, timestamptz)  from public, anon, authenticated;
revoke execute on function public.ip_ante(bigint, bigint)             from public, anon;
grant  execute on function public.ip_ante(bigint, bigint)             to authenticated;

-- 옛 앱(0.16 이하)은 ip_ante를 몰라 판마다 일어나게 된다 (ADR-0010)
update public.client_policy set min_version = '0.17.0';
