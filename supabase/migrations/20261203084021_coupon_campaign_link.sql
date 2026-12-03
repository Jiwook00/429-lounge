alter table public.coupon_campaigns
  add column link_url text check (
    char_length(link_url) <= 2048
    and link_url ~* '^https://[^/?#@[:space:]]+([/?#][^[:space:]]*)?$'
  );

-- 기존 호출 방식은 유지하고 활성 쿠폰의 선택형 링크만 추가한다.
drop function public.active_coupon_campaign();
create function public.active_coupon_campaign()
returns table (id text, title text, link_url text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.title, c.link_url
  from public.coupon_campaigns c
  where (select auth.uid()) is not null
    and c.starts_at <= statement_timestamp()
    and c.expires_at > statement_timestamp();
$$;

revoke all on function public.active_coupon_campaign() from public, anon, authenticated;
grant execute on function public.active_coupon_campaign() to authenticated;
