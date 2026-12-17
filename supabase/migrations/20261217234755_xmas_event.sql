alter table public.client_policy
  add column season text check (season in ('xmas')),
  add column season_ends_at timestamptz;

update public.client_policy
set season = 'xmas', season_ends_at = '2026-12-27 00:00:00+09';

create table public.xmas_event (
  singleton boolean primary key default true check (singleton),
  starts_on date not null,
  ends_on date not null check (ends_on >= starts_on),
  rewards jsonb not null
);

-- 지급 구간은 한국 날짜 양끝을 포함한다. cutoff는 0~99 추첨값의 미만 기준 누적 확률이다.
insert into public.xmas_event (starts_on, ends_on, rewards)
values ('2026-12-24', '2026-12-24',
  '[{"amount":2412,"cutoff":50},{"amount":5000,"cutoff":80},{"amount":12240,"cutoff":95},{"amount":24120,"cutoff":100}]');

create table public.xmas_gifts (
  player_id uuid primary key references public.players(id) on delete cascade,
  amount integer not null check (amount > 0),
  created_at timestamptz not null default now()
);

alter table public.xmas_event enable row level security;
alter table public.xmas_gifts enable row level security;
revoke all on public.xmas_event, public.xmas_gifts from public, anon, authenticated;

create function public.xmas_gift_status()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  today date := (statement_timestamp() at time zone 'Asia/Seoul')::date;
  has_name boolean;
  gift_amount integer;
  in_window boolean;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select named into has_name from public.players where id = uid;
  select amount into gift_amount from public.xmas_gifts where player_id = uid;
  select today between starts_on and ends_on into in_window
    from public.xmas_event where singleton;
  return jsonb_build_object(
    'available', coalesce(has_name and in_window, false) and gift_amount is null,
    'opened', gift_amount is not null,
    'amount', gift_amount
  );
end $$;

create function public.open_xmas_gift()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  today date := (statement_timestamp() at time zone 'Asia/Seoul')::date;
  event public.xmas_event;
  gift_amount integer;
  balance bigint;
  roll integer;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select * into event from public.xmas_event where singleton;
  if not found or today not between event.starts_on and event.ends_on then
    raise exception 'not_today';
  end if;
  -- 같은 지갑 요청을 직렬화한다. 지급 여부는 선물 기록 삽입으로 판단한다.
  perform 1 from public.players where id = uid and named for no key update;
  if not found then raise exception 'not_named'; end if;

  roll := floor(random() * 100)::integer;
  select prize.amount into strict gift_amount
  from jsonb_to_recordset(event.rewards) as prize(amount integer, cutoff integer)
  where roll < prize.cutoff
  order by prize.cutoff
  limit 1;

  insert into public.xmas_gifts (player_id, amount) values (uid, gift_amount)
    on conflict (player_id) do nothing;
  if not found then raise exception 'already_opened'; end if;

  update public.players set chips = chips + gift_amount where id = uid
    returning chips into balance;
  return jsonb_build_object('amount', gift_amount, 'chips', balance);
end $$;

revoke all on function public.xmas_gift_status(), public.open_xmas_gift() from public, anon, authenticated;
grant execute on function public.xmas_gift_status(), public.open_xmas_gift() to authenticated;
