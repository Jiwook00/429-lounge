-- 공개가 기본이다. 비공개로 바꾼 회원만 별도 보관한다.
create table public.token_board_opt_out (
  player_id uuid primary key references public.players (id) on delete cascade
);

alter table public.token_board_opt_out enable row level security;
revoke all on public.token_board_opt_out from public, anon, authenticated;

-- 인자 없이 내 설정을 읽고, 켬/끔을 넘기면 내 설정만 바꾼다.
create function public.token_board_visibility(p_visible boolean default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  member_id uuid := auth.uid();
begin
  if member_id is null then raise exception 'not_authenticated'; end if;
  if p_visible then
    delete from public.token_board_opt_out where player_id = member_id;
  elsif p_visible = false then
    insert into public.token_board_opt_out (player_id) values (member_id) on conflict do nothing;
  end if;
  return not exists (select 1 from public.token_board_opt_out where player_id = member_id);
end $$;

create index token_claims_board_day_idx on public.token_claims (day) where fresh_tokens > 0;

create function public.weekly_token_board(p_top int default 10)
returns table (rank int, name text, tokens bigint, me boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  member_id uuid := auth.uid();
  week_start date := date_trunc('week', now() at time zone 'Asia/Seoul')::date;
begin
  if member_id is null then raise exception 'not_authenticated'; end if;
  return query
  with totals as (
    -- 날짜는 기기 기준이다. 마지막 환전 갱신 시각으로 하루치를 옮기지 않는다.
    select p.id, p.name, sum(c.fresh_tokens)::bigint as tokens
    from public.token_claims c
    join public.players p on p.id = c.player_id
    where c.day >= week_start and c.day < week_start + 7
      and c.fresh_tokens > 0 and p.named
      and not exists (select 1 from public.token_board_opt_out o where o.player_id = p.id)
    group by p.id
  ), ranked as (
    select (rank() over (order by t.tokens desc))::int as rank, t.name, t.tokens, t.id = member_id as me
    from totals t
  )
  select r.rank, r.name, r.tokens, r.me
  from ranked r
  where r.rank <= least(greatest(p_top, 1), 10) or r.me
  order by r.rank, r.name;
end $$;

revoke execute on function public.token_board_visibility(boolean), public.weekly_token_board(int)
  from public, anon;
grant execute on function public.token_board_visibility(boolean), public.weekly_token_board(int)
  to authenticated;
