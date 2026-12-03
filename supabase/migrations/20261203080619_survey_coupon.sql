-- 마감 시각을 정한 뒤 운영자가 설정하면 수령을 연다.
create table public.survey_coupon (
  code text primary key check (code = '7777'),
  expires_at timestamptz
);
insert into public.survey_coupon (code) values ('7777');

-- 게임 밖 지급 누계에만 쓰는 기록. 설문 응답과 연결하는 정보는 받지 않는다.
create table public.survey_coupon_claims (
  player_id uuid primary key references public.players(id) on delete cascade,
  amount integer not null check (amount = 7777)
);

alter table public.survey_coupon enable row level security;
alter table public.survey_coupon_claims enable row level security;
revoke all on public.survey_coupon, public.survey_coupon_claims from public, anon, authenticated;

create function public.redeem_survey_coupon(p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  wallet public.players;
  deadline timestamptz;
  reward constant integer := 7777;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select expires_at into deadline from public.survey_coupon where code = p_code;
  if not found then raise exception 'invalid_coupon'; end if;

  select * into wallet from public.players where id = uid for update;
  if not found then raise exception 'no_player'; end if;
  if exists (select 1 from public.survey_coupon_claims where player_id = uid) then
    -- 응답이 유실된 경우에도 받은 사실과 최신 지갑을 돌려준다.
    return jsonb_build_object('granted', 0, 'player', to_jsonb(wallet));
  end if;
  if deadline is null then raise exception 'coupon_unavailable'; end if;
  if clock_timestamp() >= deadline then raise exception 'coupon_expired'; end if;

  insert into public.survey_coupon_claims (player_id, amount) values (uid, reward);
  update public.players set chips = chips + reward where id = uid returning * into wallet;
  return jsonb_build_object('granted', reward, 'player', to_jsonb(wallet));
end $$;

revoke all on function public.redeem_survey_coupon(text) from public, anon, authenticated;
grant execute on function public.redeem_survey_coupon(text) to authenticated;
