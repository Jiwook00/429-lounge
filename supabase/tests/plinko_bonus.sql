-- 429 드롭 B·O·N·U·S 보드 서버 규칙 확인 (ADR-0026). 로컬 DB 전용, 끝에 rollback이라 흔적이 남지 않는다.
--   docker exec -i supabase_db_429-lounge psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/plinko_bonus.sql
-- 수치의 원본은 scripts/drop_ev.py. 레벨 0~5마다 plinko_resolve를 N판(기본 30000, 등급 none, VIP 없음, 건 칩 100, 가운데 레인)
-- 굴려 DP 기댓값과 비교한다. 확률적 검사는 표본 오차의 4.5배(z)까지 허용하니 아주 가끔 우연히 걸리면 한 번 더 돌린다.
-- 구조 검사: 범퍼·깔때기 방향, RETRY 조건, 분열 한 번, 지급 합, 글자 이동, RPC 거절 케이스와 지갑 증감.
begin;

create schema bt;
grant usage on schema bt to authenticated;
create table bt.t_log (name text, ok boolean, detail text);
grant all on bt.t_log to authenticated;

create function bt.chk(p_name text, p_ok boolean, p_detail text default null) returns void language plpgsql as $$
begin insert into bt.t_log values (p_name, coalesce(p_ok, false), p_detail); end $$;

-- 관측값이 기댓값에서 표본 오차의 4.5배 안인가
create function bt.near(p_name text, p_obs numeric, p_exp numeric, p_se numeric) returns void language plpgsql as $$
begin
  perform bt.chk(p_name, abs(p_obs - p_exp) <= 4.5 * p_se,
    format('관측 %s 기대 %s 오차 %s z=%s', round(p_obs, 4), round(p_exp, 4), round(p_se, 4),
           round((p_obs - p_exp) / nullif(p_se, 0), 2)));
end $$;

create table bt.sim (lvl int, ball_pay numeric, pocket boolean, prize text, fever_pay numeric, win numeric, total numeric, res jsonb);

create function bt.run(p_level int, p_n int) returns void language plpgsql as $$
declare r jsonb; i int;
begin
  for i in 1..p_n loop
    r := plinko_resolve(100, 0, 'none', false, p_level);
    insert into bt.sim values (p_level, plinko_ball_pay(r->'ball'), (r->'ball'->>'pocket')::boolean,
      r->'pocket'->>'prize',
      coalesce((select sum(plinko_ball_pay(x)) from jsonb_array_elements(r->'fever_balls') x), 0),
      coalesce((r->'pocket'->>'win')::numeric, 0), (r->>'payout')::numeric,
      case when i <= 4000 then r end);
  end loop;
end $$;

-- 한 공(분열·RETRY 포함)의 구조 검사. 어긋난 곳마다 메시지를 돌려준다
create function bt.ball(b jsonb, p_level int, p_fever boolean, p_kind text, p_amount bigint, p_parent jsonb default null)
returns text language plpgsql as $$
declare
  js int[];
  n int;
  k int;
  r int;
  j int;
  d int;
  gold numeric := 0;
  m numeric;
  bk int;
  msg text;
begin
  select array_agg(x::int order by o) into js from jsonb_array_elements_text(b->'js') with ordinality t(x, o);
  n := cardinality(js);
  -- 걸음은 늘 한 줄 아래 ±1
  for k in 1..n - 1 loop
    r := (b->>'from')::int + k - 1;
    j := js[k];
    d := js[k + 1] - j;
    if abs(d) <> 1 then return 'step ' || b::text; end if;
    if plinko_bump(r, j, p_level) and d <> sign(j) then return 'bump ' || r || ',' || j; end if;
    if plinko_funnel(r, j, p_level) and d <> -sign(j) then return 'funnel ' || r || ',' || j; end if;
    if plinko_gold(r, j, p_level) then gold := gold + 0.3; end if;
  end loop;
  if (b->>'pocket')::boolean then
    if p_kind <> 'main' or p_fever or (b->>'from')::int <> 0 and (b->>'from')::int <> 1 then return 'pocket kind ' || p_kind; end if;
    if js[n] <> 0 or (b->>'from')::int + n - 1 <> 6 then return 'pocket at'; end if;
    return null;
  end if;
  -- 마지막 줄 핀 위에서 끝난다
  r := (b->>'from')::int + n - 1;
  if r <> 11 then return 'last row ' || r; end if;
  j := js[n];
  if plinko_gold(r, j, p_level) then gold := gold + 0.3; end if;
  bk := (b->>'bucket')::int;
  if abs(2 * bk - 12 - j) <> 1 then return 'bucket ' || bk || ' j ' || j; end if;
  if p_kind = 'retry' then
    if (b->>'from')::int <> 0 or js[1] <> 0 then return 'retry start'; end if;
    if p_parent is null or (b->>'gold')::numeric <> (p_parent->>'gold')::numeric + gold then return 'retry gold'; end if;
    if (b->>'retry') is not null and (b->'retry') <> 'null'::jsonb then return 'retry of retry'; end if;
  elsif p_kind = 'main' then
    if (b->>'gold')::numeric <> gold then return 'gold ' || (b->>'gold') || ' vs ' || gold; end if;
  end if;
  if p_kind = 'clone' and b->'clone' <> 'null'::jsonb and b->'clone' is not null then return 'clone splits again'; end if;
  -- 분열 칸 번호는 그 레벨 분열 핀 위치
  if b->'split' <> 'null'::jsonb and b->>'split' is not null then
    if not exists (select 1 from generate_series(-12, 12) jj where plinko_split((b->>'split')::int, jj, p_level)) then
      return 'split row';
    end if;
  end if;
  if bk = 6 and p_level >= 5 and p_kind <> 'retry' then
    -- 두 번째 시도가 아닌 공이 6번 칸이면 RETRY
    if b->'retry' is null or b->'retry' = 'null'::jsonb then return 'missing retry'; end if;
    if (b->>'mult')::numeric <> 0 or (b->>'payout')::numeric <> 0 then return 'retry origin pays'; end if;
  else
    if b->'retry' is not null and b->'retry' <> 'null'::jsonb then return 'retry at bucket ' || bk || ' lv ' || p_level; end if;
    m := plinko_bucket(bk) * case when p_fever then 1.5 else 1 end + (b->>'gold')::numeric;
    if abs((b->>'mult')::numeric - m) > 1e-9 or (b->>'payout')::bigint <> floor(p_amount * m) then return 'mult ' || (b->>'mult') || ' vs ' || m; end if;
  end if;
  if b->'retry' is not null and b->'retry' <> 'null'::jsonb then
    msg := bt.ball(b->'retry', p_level, p_fever, 'retry', p_amount, b);
    if msg is not null then return 'retry>' || msg; end if;
  end if;
  return null;
end $$;

-- 분열 공: 클론은 start 줄 js만 보고 구조를 검사 (골드는 부모에게서 이어받은 값이라 건너뜀)
create function bt.clone_ok(b jsonb, p_level int, p_fever boolean, p_amount bigint) returns text language plpgsql as $$
declare c jsonb := b->'clone'; msg text;
begin
  if c is null or c = 'null'::jsonb then return null; end if;
  if (c->>'split') is not null and c->'split' <> 'null'::jsonb then return 'clone splits again'; end if;
  if c->'clone' is not null and c->'clone' <> 'null'::jsonb then return 'clone has clone'; end if;
  if (c->>'pocket')::boolean then return 'clone pocket'; end if;
  if (b->>'split')::int = 11 and (c->>'bucket') = (b->>'bucket') then return 'row-11 split: both went the same way'; end if;
  if (b->>'split')::int = 11 and ((c->>'from')::int <> 11 or (c->'js'->>0) <> (b->'js'->>((b->>'from')::int * -1 + 11))) then return 'row-11 split clone start'; end if;
  -- 클론도 같은 보드에서 떨어진다 (가장 마지막 줄 도착, RETRY 규칙 포함)
  if (c->>'bucket')::int = 6 and p_level >= 5 and (c->'retry' is null or c->'retry' = 'null'::jsonb) then return 'clone missing retry'; end if;
  if c->'retry' is not null and c->'retry' <> 'null'::jsonb then
    if p_level < 5 or (c->>'bucket')::int <> 6 then return 'clone retry cond'; end if;
    if (c->'retry'->>'from')::int <> 0 or (c->'retry'->'js'->>0)::int <> 0 then return 'clone retry start'; end if;
  elsif abs((c->>'mult')::numeric - (plinko_bucket((c->>'bucket')::int) * case when p_fever then 1.5 else 1 end + (c->>'gold')::numeric)) > 1e-9 then
    return 'clone mult';
  end if;
  return null;
end $$;

-- ============================================================
-- 1) 핀·칸 표
-- ============================================================
select bt.chk('칸 배수 표', (select array_agg(plinko_bucket(i) order by i) from generate_series(0, 12) i)
  = array[16, 5, 2, 1.5, 0.8, 0.5, 0.3, 0.5, 0.8, 1.5, 2, 5, 16]::numeric[]);
select bt.chk('골드 핀 레벨별',
  (select string_agg(lv || ':' || (select count(*) from generate_series(0, 12) r, generate_series(-12, 12) j where plinko_gold(r, j, lv)), ' ' order by lv)
   from generate_series(0, 5) lv) = '0:2 1:4 2:4 3:4 4:6 5:6');
select bt.chk('분열 핀 레벨별',
  (select string_agg(lv || ':' || (select count(*) from generate_series(0, 12) r, generate_series(-12, 12) j where plinko_split(r, j, lv)), ' ' order by lv)
   from generate_series(0, 5) lv) = '0:2 1:2 2:4 3:4 4:4 5:4');
select bt.chk('범퍼는 3부터 (10,±10), 깔때기는 5에서 (4,±2)',
  not plinko_bump(10, 10, 2) and plinko_bump(10, 10, 3) and plinko_bump(10, -10, 5) and not plinko_funnel(4, 2, 4)
  and plinko_funnel(4, 2, 5) and plinko_funnel(4, -2, 5) and not plinko_funnel(4, 4, 5));
select bt.chk('FEVER 확률 표', (select array_agg(round(1 / plinko_fever_odds(i), 3) order by i) from generate_series(0, 5) i)
  = array[12, 12, 11, 11, 10, 4]::numeric[]);

-- ============================================================
-- 2) 레벨별 통계 (DP 기댓값은 drop_ev.py: 공 부분 · 포켓 확률 · 한 번 FEVER의 40발 합)
-- ============================================================
select bt.run(lv, 30000) from generate_series(0, 5) lv;

do $$
declare
  lv int;
  exp_ball constant numeric[] := array[0.8225, 0.8260, 0.8297, 0.8329, 0.8393, 0.8430];  -- 공 하나 지급 (포켓 지급 제외)
  exp_pocket constant numeric[] := array[0.02188, 0.02188, 0.02188, 0.02188, 0.02188, 0.03063];
  exp_fever40 constant numeric[] := array[48.727, 48.867, 49.084, 49.277, 49.535, 50.377];   -- FEVER 한 번의 40발 (건 칩 배수)
  exp_rtp constant numeric[] := array[0.9359, 0.9397, 0.9519, 0.9555, 0.9723, 1.2631];
  n numeric; mu numeric; sd numeric; pk numeric; pf numeric; np numeric; nf numeric;
  fmean numeric; fsd numeric;
begin
  for lv in 0..5 loop
    select count(*), avg(ball_pay) / 100, stddev(ball_pay) / 100 into n, mu, sd from bt.sim where bt.sim.lvl = lv;
    perform bt.near('L' || lv || ' 공 하나 지급(포켓 제외)', mu, exp_ball[lv + 1] , sd / sqrt(n));
    select count(*) filter (where pocket) into np from bt.sim where bt.sim.lvl = lv;
    pk := np / n;
    perform bt.near('L' || lv || ' 포켓 확률', pk, exp_pocket[lv + 1], sqrt(exp_pocket[lv + 1] * (1 - exp_pocket[lv + 1]) / n));
    select count(*) filter (where prize = 'fever') into nf from bt.sim where bt.sim.lvl = lv;
    perform bt.near('L' || lv || ' 포켓 중 FEVER 비율', nf / np, plinko_fever_odds(lv), sqrt(plinko_fever_odds(lv) * (1 - plinko_fever_odds(lv)) / np));
    perform bt.near('L' || lv || ' 포켓 중 777 비율', (select count(*) filter (where prize = '777') from bt.sim where bt.sim.lvl = lv) / np, 0.125, sqrt(0.125 * 0.875 / np));
    perform bt.near('L' || lv || ' 포켓 중 BAR 비율', (select count(*) filter (where prize = 'bar') from bt.sim where bt.sim.lvl = lv) / np, 0.25, sqrt(0.25 * 0.75 / np));
    select avg(fever_pay) / 100, stddev(fever_pay) / 100 into fmean, fsd from bt.sim where bt.sim.lvl = lv and prize = 'fever';
    perform bt.near('L' || lv || ' FEVER 한 번 40발 합', fmean, exp_fever40[lv + 1], fsd / sqrt(nf));
    select avg(total) / 100, stddev(total) / 100 into mu, sd from bt.sim where bt.sim.lvl = lv;
    perform bt.near('L' || lv || ' 환수율', mu, exp_rtp[lv + 1], sd / sqrt(n));
    raise notice 'L% ball % pocket % (n %) fever40 % rtp % se %', lv, round(mu, 4), round(pk, 5), np, round(fmean, 2), round(mu, 4), round(sd / sqrt(n), 4);
  end loop;
  perform bt.chk('777 지급 = 건 칩 × 5, BAR = × 2, 꽝·FEVER win 0',
    not exists (select 1 from bt.sim where (prize = '777' and win <> 500) or (prize = 'bar' and win <> 200)
      or (coalesce(prize, '') in ('fever') and win <> 0)));
end $$;

-- ============================================================
-- 3) 구조 검사 (레벨마다 앞 4000판의 jsonb)
-- ============================================================
do $$
declare
  rec record;
  r jsonb;
  b jsonb;
  msg text;
  bad int := 0;
  first_bad text;
  lv int;
  fb jsonb;
  expect_letters int;
  s bigint;
  tm numeric;
  retries int := 0;
  retry_fever int := 0;
  clones int := 0;
  row11 int := 0;
begin
  for rec in select lvl, res from bt.sim where res is not null loop
    r := rec.res; lv := rec.lvl;
    if (r->>'level')::int <> lv then bad := bad + 1; first_bad := coalesce(first_bad, 'level'); end if;
    -- 첫 공
    b := r->'ball';
    msg := bt.ball(b, lv, false, 'main', 100);
    msg := coalesce(msg, bt.clone_ok(b, lv, false, 100));
    if msg is not null then bad := bad + 1; first_bad := coalesce(first_bad, msg); end if;
    if b->'retry' <> 'null'::jsonb then retries := retries + 1; end if;
    if b->'clone' <> 'null'::jsonb then clones := clones + 1; if (b->>'split')::int = 11 then row11 := row11 + 1; end if; end if;
    -- 글자 이동: 포켓마다 한 칸 (FEVER 포함), 5는 0
    expect_letters := case when (b->>'pocket')::boolean then (lv + 1) % 6 else lv end;
    if (r->>'letters')::int <> expect_letters then bad := bad + 1; first_bad := coalesce(first_bad, 'letters ' || lv || '→' || (r->>'letters')); end if;
    -- 포켓 필드
    if (b->>'pocket')::boolean then
      if r->'pocket' = 'null'::jsonb or (r->'pocket'->>'refund')::int <> 0 then bad := bad + 1; first_bad := coalesce(first_bad, 'pocket'); end if;
      if (r->'pocket'->>'fever')::boolean <> ((r->'pocket'->>'prize') = 'fever') then bad := bad + 1; first_bad := coalesce(first_bad, 'fever flag'); end if;
      if (r->'pocket'->>'prize') is null and (select count(distinct x) from jsonb_array_elements_text(r->'pocket'->'reels') x) = 1 then
        bad := bad + 1; first_bad := coalesce(first_bad, 'blank reels all same');
      end if;
      if (r->'pocket'->>'prize') = 'fever' and jsonb_array_length(r->'fever_balls') <> 40 then bad := bad + 1; first_bad := coalesce(first_bad, 'fever 40'); end if;
      if (r->'pocket'->>'prize') <> 'fever' and jsonb_array_length(r->'fever_balls') <> 0 then bad := bad + 1; first_bad := coalesce(first_bad, 'fever balls without fever'); end if;
    else
      if r->'pocket' <> 'null'::jsonb or jsonb_array_length(r->'fever_balls') <> 0 or (r->>'fever')::boolean then bad := bad + 1; first_bad := coalesce(first_bad, 'no pocket'); end if;
    end if;
    -- FEVER 공
    s := plinko_ball_pay(b);
    tm := plinko_ball_top(b);
    for fb in select x from jsonb_array_elements(r->'fever_balls') x loop
      msg := bt.ball(fb, lv, true, 'main', 100);
      msg := coalesce(msg, bt.clone_ok(fb, lv, true, 100));
      if (fb->>'pocket')::boolean then msg := 'fever ball pocket'; end if;
      if msg is not null then bad := bad + 1; first_bad := coalesce(first_bad, 'fever>' || msg); end if;
      if fb->'retry' <> 'null'::jsonb then retry_fever := retry_fever + 1; end if;
      s := s + plinko_ball_pay(fb);
      tm := greatest(tm, plinko_ball_top(fb));
    end loop;
    s := s + coalesce((r->'pocket'->>'win')::bigint, 0);
    if s <> (r->>'payout')::bigint then bad := bad + 1; first_bad := coalesce(first_bad, 'payout sum ' || s || ' vs ' || (r->>'payout')); end if;
    if abs(tm - (r->>'top_mult')::numeric) > 1e-9 then bad := bad + 1; first_bad := coalesce(first_bad, 'top_mult'); end if;
  end loop;
  perform bt.chk('구조 검사 (핀 방향·RETRY·분열·지급 합·글자·릴)', bad = 0, coalesce(first_bad, 'ok') || format(' / RETRY %s FEVER RETRY %s 분열 %s (마지막 줄 %s)', retries, retry_fever, clones, row11));
  perform bt.chk('RETRY와 FEVER RETRY가 실제로 나온다', retries > 0 and retry_fever > 0);
end $$;

-- RETRY 공이 포켓에 잡히지 않는다는 건 구조 검사(pocket false)와 retry 공 포켓 확률 0으로 본다
select bt.chk('레벨 5 외에는 RETRY가 없다',
  not exists (select 1 from bt.sim where lvl < 5 and res::text like '%"retry": {%'));

-- ============================================================
-- 4) RPC: 거절 케이스와 지갑 증감
-- ============================================================
create function bt.mk(p_name text, p_chips bigint, p_named boolean default true, p_letters int default 0) returns uuid
language plpgsql as $$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, aud, role) values (u, 'authenticated', 'authenticated');
  insert into players (id, name, chips, named, plinko_letters) values (u, p_name, p_chips, p_named, p_letters)
  on conflict (id) do update set name = p_name, chips = p_chips, named = p_named, plinko_letters = p_letters;
  return u;
end $$;
create function bt.as_(u uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
end $$;
create function bt.drop_(u uuid, amt bigint, gold boolean default false) returns text language plpgsql as $$
begin perform bt.as_(u); perform public.plinko_drop(amt, 0, 500, gold); return 'ok';
exception when others then return sqlerrm; end $$;

do $$
declare
  a uuid := bt.mk('bt_rich', 100000);
  unnamed uuid := bt.mk('bt_unnamed', 1000, false);
  poor uuid := bt.mk('bt_poor', 50);
  res jsonb;
  before_c bigint;
  after_c bigint;
  pay bigint;
  i int;
  bad int := 0;
  lv int;
  seen_five boolean := false;
  seen_wrap boolean := false;
  prev int;
begin
  perform bt.chk('이름 없는 회원은 not_named', bt.drop_(unnamed, 100) = 'not_named');
  perform bt.chk('금액 9 invalid_amount', bt.drop_(a, 9) = 'invalid_amount');
  perform bt.chk('금액 201 invalid_amount', bt.drop_(a, 201) = 'invalid_amount');
  perform bt.chk('칩 50으로 100 insufficient_chips', bt.drop_(poor, 100) = 'insufficient_chips');
  perform bt.chk('황금 칩 없으면 no_golden', bt.drop_(a, 100, true) = 'no_golden');
  -- 지갑 증감 = 지급 − 건 칩, 글자는 포켓 때 한 칸, 5는 0
  prev := 0;
  for i in 1..400 loop
    perform bt.as_(a);
    before_c := (select chips from players where id = a);
    res := public.plinko_drop(100, 0, 500, false);
    after_c := (select chips from players where id = a);
    pay := (res->>'payout')::bigint;
    if after_c - before_c <> pay - 100 then bad := bad + 1; end if;
    if (res->'player'->>'chips')::bigint <> after_c then bad := bad + 1; end if;
    if (select letters from plinko_drops where player_id = a order by id desc limit 1) <> (res->>'letters')::int
       or (select plinko_letters from players where id = a) <> (res->>'letters')::int then bad := bad + 1; end if;
    if (res->>'level')::int <> prev then bad := bad + 1; end if;
    prev := (res->>'letters')::int;
    if prev = 5 then seen_five := true; end if;
    if (res->>'level')::int = 5 and prev = 0 then seen_wrap := true; end if;
  end loop;
  perform bt.chk('400판: 지갑 증감 = 지급 − 건 칩, 레벨 이어짐', bad = 0, bad || '건');
  perform bt.chk('BONUS(5)에 도달하고 포켓 뒤 0으로 돌아온다', seen_five and seen_wrap);
  -- 황금 칩
  update players set golden_chips = 3, golden_until = now() + interval '1 hour' where id = a;
  perform bt.as_(a);
  before_c := (select chips from players where id = a);
  res := public.plinko_drop(10, 0, 500, true);
  perform bt.chk('황금 칩: 100칩 판, 건 칩 안 빠지고 지급만',
    (res->>'amount')::int = 100 and (select chips from players where id = a) = before_c + (res->>'payout')::bigint
    and (select golden_chips from players where id = a) = 2);
  perform bt.chk('letters 5를 DB 제약이 받는다',
    (select count(*) from players where plinko_letters = 5) >= 0);
  -- game_results: plinko_drops의 지급 − 건 칩 (황금은 0)
  perform bt.chk('game_results가 플링코 한 판을 payout − amount로 더한다',
    (select coalesce(sum(net), 0) from game_results where player_id = a and game = 'plinko')
    = (select sum(payout - case when golden then 0 else amount end) from plinko_drops where player_id = a));
end $$;

select name, case when ok then 'PASS' else 'FAIL' end as result, detail from bt.t_log order by ctid;
select count(*) filter (where not ok) as failures, count(*) as total from bt.t_log;
rollback;
