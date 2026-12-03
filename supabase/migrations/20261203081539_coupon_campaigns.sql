drop function public.redeem_survey_coupon(text);

alter table public.survey_coupon rename to coupon_campaigns;
alter table public.coupon_campaigns
  drop constraint survey_coupon_pkey,
  drop constraint survey_coupon_code_check,
  add column id text primary key default 'survey',
  add column title text not null default '설문 보상 쿠폰',
  add column starts_at timestamptz not null default now(),
  add column amount integer not null default 7777,
  add check (char_length(btrim(id)) between 1 and 60),
  add check (char_length(btrim(title)) between 1 and 40),
  add check (char_length(code) between 1 and 64 and code = btrim(code)),
  add check (amount > 0);

-- 기존 쿠폰의 유효 시작 시각은 그대로 열어 둔다.
update public.coupon_campaigns set starts_at = '-infinity' where id = 'survey';
alter table public.coupon_campaigns
  alter column id drop default,
  alter column title drop default,
  add check (expires_at > starts_at),
  add constraint coupon_campaigns_no_overlap
    exclude using gist (tstzrange(starts_at, expires_at, '[)') with &&)
    where (expires_at is not null);

alter table public.survey_coupon_claims rename to coupon_claims;
alter table public.coupon_claims
  drop constraint survey_coupon_claims_pkey,
  drop constraint survey_coupon_claims_amount_check,
  add column campaign_id text not null default 'survey' references public.coupon_campaigns(id),
  add primary key (campaign_id, player_id),
  add check (amount > 0);
alter table public.coupon_claims alter column campaign_id drop default;
create index coupon_claims_player_idx on public.coupon_claims (player_id);

-- 입력란에 필요한 값만 보낸다.
create function public.active_coupon_campaign()
returns table (id text, title text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.title
  from public.coupon_campaigns c
  where (select auth.uid()) is not null
    and c.starts_at <= statement_timestamp()
    and c.expires_at > statement_timestamp();
$$;

create function public.redeem_coupon(p_campaign_id text, p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  wallet public.players;
  campaign public.coupon_campaigns;
  t timestamptz;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select * into wallet from public.players where id = uid for update;
  if not found then raise exception 'no_player'; end if;

  select * into campaign from public.coupon_campaigns where id = p_campaign_id for share;
  if not found then raise exception 'coupon_unavailable'; end if;
  if p_code is distinct from campaign.code then raise exception 'invalid_coupon'; end if;
  if exists (select 1 from public.coupon_claims where campaign_id = campaign.id and player_id = uid) then
    return jsonb_build_object('granted', 0, 'player', to_jsonb(wallet));
  end if;
  t := clock_timestamp();
  if campaign.expires_at is null or t < campaign.starts_at then raise exception 'coupon_unavailable'; end if;
  if t >= campaign.expires_at then raise exception 'coupon_expired'; end if;

  insert into public.coupon_claims (campaign_id, player_id, amount) values (campaign.id, uid, campaign.amount);
  update public.players set chips = chips + campaign.amount where id = uid returning * into wallet;
  return jsonb_build_object('granted', campaign.amount, 'player', to_jsonb(wallet));
end $$;

revoke all on function public.active_coupon_campaign(), public.redeem_coupon(text, text) from public, anon, authenticated;
grant execute on function public.active_coupon_campaign(), public.redeem_coupon(text, text) to authenticated;
