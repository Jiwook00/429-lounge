-- 정산된 한 판 단위로 합친 뒤 지급액과 정산 시각으로 순서를 정한다.
create function public.weekly_game_record(p_game text)
returns table(name text, payout bigint, stake bigint, golden bigint)
language sql stable security definer set search_path = '' as $$
  with week as (
    select date_trunc('week', now() at time zone 'Asia/Seoul') at time zone 'Asia/Seoul' as start_at
  ), rounds(player_id, paid, cash, gold, ended) as (
    select player_id, s.payout, case when s.golden then 0 else amount end,
           case when s.golden then 1 else 0 end, created_at
    from public.slot_spins s, week where p_game = 'slot' and created_at >= start_at
    union all
    select player_id, sum(b.payout), sum(case when b.golden then 0 else amount end),
           sum(case when b.golden then amount / 100 else 0 end), settled_at
    from public.roulette_bets b join public.roulette_rounds r on r.id = b.round_id, week
    where p_game = 'roulette' and settled_at >= start_at and r.result <> 0
    group by r.id, player_id
    union all
    select player_id, s.payout, case when s.golden then 0 else amount * case when doubled then 2 else 1 end end,
           case when s.golden then 1 else 0 end, settled_at
    from public.bj_seats s join public.bj_rounds r on r.id = s.round_id, week
    where p_game = 'blackjack' and settled_at >= start_at and result in ('win','blackjack')
    union all
    select player_id, d.payout, case when d.golden then 0 else amount end,
           case when d.golden then 1 else 0 end, created_at
    from public.plinko_drops d, week where p_game = 'plinko' and created_at >= start_at
      and d.payout > coalesce((result #>> '{pocket,refund}')::bigint, 0)
    union all
    select player_id, s.payout, put, 0, settled_at
    from public.ip_hand_seats s join public.ip_hands h on h.id = s.hand_id, week
    where p_game = 'indian_poker' and settled_at >= start_at
  )
  select p.name, paid::bigint, cash::bigint, gold::bigint
  from rounds join public.players p on p.id = player_id
  where paid > cash and ended <= now()
  order by paid desc, ended, player_id, cash, gold limit 1
$$;
revoke all on function public.weekly_game_record(text) from public, anon;
grant execute on function public.weekly_game_record(text) to authenticated;
