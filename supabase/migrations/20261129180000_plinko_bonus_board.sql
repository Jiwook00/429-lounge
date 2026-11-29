-- 429 드롭 3판: B·O·N·U·S 보드 (ADR-0026). 수치의 원본은 scripts/drop_ev.py.
--   레벨 = 켜진 글자 수 0~5 (players.plinko_letters). 포켓마다(FEVER 포함) 한 칸 오르고, 5(BONUS)는 다음 포켓에서 0으로.
--   핀은 레벨이 오를수록 앞 레벨 핀에 더해진다.
--     0 기본  골드 (8,±4) · 분열 (10,±8)
--     1 B     골드 (8,±8)
--     2 O     분열 (11,±9)
--     3 N     범퍼 (10,±10): 맞으면 무조건 바깥(j 부호 방향)으로
--     4 U     골드 (7,±7)
--     5 S     깔때기 (4,±2): 맞으면 무조건 안쪽으로 / RETRY 칸: 가운데 6번 칸
--   칸 배수 16 5 2 1.5 0.8 0.5 0.3 0.5 0.8 1.5 2 5 16 (×1.4 → ×1.5).
--   FEVER 공도 그 판의 보드 그대로 (골드·분열·범퍼·깔때기·RETRY). 포켓만 FEVER 공을 잡지 않는다. 40개 × 1.5.
--   RETRY: BONUS 보드에서 어떤 공이든 6번 칸에 떨어지면 지급 없이(mult 0) 가운데 레인(0줄 j=0)에서 한 번 더 떨어진다.
--     골드를 이어받고, 분열은 다시 하고, 포켓은 지나가며, 또 RETRY는 안 된다.
--   포켓 결과: FEVER 레벨별 1/12 1/12 1/11 1/11 1/10 1/4, 777 1/8 (건 칩 ×5), BAR 1/4 (×2), 나머지 꽝. 20% 환급은 없앴다.
--   분열 핀이 마지막 줄(11)에 있으면(O 레벨) 분열 공은 같은 핀(from 11, js [j])에서 반대 방향으로 바로 떨어진다.
-- 환수율(DP): 레벨별 기본 등급 93.6 / 94.0 / 95.2 / 95.6 / 97.2 / 126.3%, 같은 금액 99.0%, VIP HOUR 107.8%.

alter table public.players drop constraint players_plinko_letters_check;
alter table public.players add constraint players_plinko_letters_check check (plinko_letters between 0 and 5);

-- ============================================================
-- 레벨별 핀. 좌표 (줄 r, 칸 j)
-- ============================================================

create or replace function public.plinko_gold(p_r int, p_j int, p_level int)
returns boolean
language sql immutable as $$
  select (p_r = 8 and abs(p_j) = 4)
      or (p_level >= 1 and p_r = 8 and abs(p_j) = 8)
      or (p_level >= 4 and p_r = 7 and abs(p_j) = 7)
$$;

create or replace function public.plinko_split(p_r int, p_j int, p_level int)
returns boolean
language sql immutable as $$
  select (p_r = 10 and abs(p_j) = 8)
      or (p_level >= 2 and p_r = 11 and abs(p_j) = 9)
$$;

-- 범퍼: 무조건 바깥으로
create function public.plinko_bump(p_r int, p_j int, p_level int)
returns boolean
language sql immutable as $$
  select p_level >= 3 and p_r = 10 and abs(p_j) = 10
$$;

-- 깔때기: 무조건 안쪽으로
create function public.plinko_funnel(p_r int, p_j int, p_level int)
returns boolean
language sql immutable as $$
  select p_level >= 5 and p_r = 4 and abs(p_j) = 2
$$;

create or replace function public.plinko_bucket(p_idx int)
returns numeric
language sql immutable as $$
  select (array[16, 5, 2, 1.5, 0.8, 0.5, 0.3, 0.5, 0.8, 1.5, 2, 5, 16]::numeric[])[p_idx + 1]
$$;

-- 레벨별 포켓 → FEVER 확률
create function public.plinko_fever_odds(p_level int)
returns numeric
language sql immutable as $$
  select (array[1.0/12, 1.0/12, 1.0/11, 1.0/11, 1.0/10, 1.0/4]::numeric[])[least(5, greatest(0, p_level)) + 1]
$$;

-- ============================================================
-- 공 하나 (분열 공·RETRY 공 포함)
-- ============================================================

drop function public.plinko_launch(int, boolean, numeric, bigint, int);
drop function public.plinko_path(int, int, boolean, numeric, boolean, numeric, bigint, int);

-- p_retried = 이미 RETRY로 다시 떨어지는 공 (포켓을 지나가고 또 RETRY하지 않는다)
-- p_dir = 첫 핀에서 정해진 방향 (마지막 줄 분열 공용, 없으면 null)
create function public.plinko_path(
  p_j int, p_row int, p_fever boolean, p_catch numeric, p_split_used boolean, p_gold numeric, p_amount bigint,
  p_level int, p_retried boolean default false, p_dir int default null
) returns jsonb
language plpgsql volatile as $$
declare
  r int := p_row;
  j int := p_j;
  js int[] := '{}';
  gold numeric := p_gold;
  used boolean := p_split_used;
  d int;
  jf int;
  b int;
  split_row int;
  clone jsonb;
  retry jsonb;
  m numeric;
begin
  loop
    js := js || j;
    if r = 6 and j = 0 and not p_fever and not p_retried and p_dir is null and random() < p_catch then
      return jsonb_build_object('from', p_row, 'js', to_jsonb(js), 'bucket', null, 'gold', gold,
        'mult', 0, 'payout', 0, 'pocket', true, 'split', split_row, 'clone', clone, 'retry', null);
    end if;
    if p_dir is null or r <> p_row then
      if plinko_gold(r, j, p_level) then gold := gold + 0.3; end if;
    end if;
    if p_dir is not null and r = p_row then
      d := p_dir;
    elsif plinko_bump(r, j, p_level) then
      d := case when j > 0 then 1 else -1 end;
    elsif plinko_funnel(r, j, p_level) then
      d := case when j > 0 then -1 else 1 end;
    else
      d := case when random() < 0.5 then 1 else -1 end;
    end if;
    if plinko_split(r, j, p_level) and not used and p_dir is null then
      used := true;
      split_row := r;
      if r = 11 then
        clone := plinko_path(j, 11, p_fever, 0, true, gold, p_amount, p_level, p_retried, -d);
      else
        clone := plinko_path(j - d, r + 1, p_fever, p_catch, true, gold, p_amount, p_level, p_retried);
      end if;
    end if;
    if r = 11 then
      jf := j + d;
      if jf > 12 then jf := j - 1; end if;
      if jf < -12 then jf := j + 1; end if;
      b := (jf + 12) / 2;
      if b = 6 and p_level >= 5 and not p_retried then
        -- RETRY 칸: 지급 없이 가운데 레인에서 한 번 더
        retry := plinko_path(0, 0, p_fever, 0, false, gold, p_amount, p_level, true);
        return jsonb_build_object('from', p_row, 'js', to_jsonb(js), 'bucket', 6, 'gold', gold,
          'mult', 0, 'payout', 0, 'pocket', false, 'split', split_row, 'clone', clone, 'retry', retry);
      end if;
      m := plinko_bucket(b) * (case when p_fever then 1.5 else 1 end) + gold;
      return jsonb_build_object('from', p_row, 'js', to_jsonb(js), 'bucket', b, 'gold', gold,
        'mult', m, 'payout', floor(p_amount * m)::bigint, 'pocket', false, 'split', split_row, 'clone', clone,
        'retry', null);
    end if;
    r := r + 1;
    j := j + d;
  end loop;
end $$;

create function public.plinko_launch(p_lane int, p_fever boolean, p_catch numeric, p_amount bigint, p_level int)
returns jsonb
language sql volatile as $$
  select case when p_lane = 0
    then plinko_path(0, 0, p_fever, p_catch, false, 0, p_amount, p_level)
    else plinko_path(p_lane, 1, p_fever, p_catch, false, 0, p_amount, p_level) end
$$;

-- 공 하나의 지급 합 (분열·RETRY 포함)
create function public.plinko_ball_pay(b jsonb)
returns bigint
language sql immutable as $$
  select case when b is null or b = 'null'::jsonb then 0
    else (b->>'payout')::bigint + plinko_ball_pay(b->'clone') + plinko_ball_pay(b->'retry') end
$$;

-- 공 하나의 최대 배수 (분열·RETRY 포함)
create function public.plinko_ball_top(b jsonb)
returns numeric
language sql immutable as $$
  select case when b is null or b = 'null'::jsonb then 0
    else greatest((b->>'mult')::numeric, plinko_ball_top(b->'clone'), plinko_ball_top(b->'retry')) end
$$;

-- p_letters = 이 판의 보드 레벨(0~5), 반환의 letters = 이 판 뒤 레벨, level = 이 판에 쓴 레벨
create or replace function public.plinko_resolve(p_amount bigint, p_lane int, p_grade text, p_vip boolean, p_letters int)
returns jsonb
language plpgsql volatile as $$
declare
  ball jsonb;
  total bigint;
  top numeric;
  pocket jsonb;
  fever_balls jsonb := '[]'::jsonb;
  syms constant text[] := array['429', '7', 'BAR', '200', '404'];
  is_fever boolean := false;
  level int := least(5, greatest(0, p_letters));
  letters int := level;
  reels text[];
  prize text;
  win bigint := 0;
  x numeric;
  f numeric;
  fb jsonb;
begin
  ball := plinko_launch(p_lane, false, plinko_catch(p_grade, p_vip), p_amount, level);
  total := plinko_ball_pay(ball);
  top := plinko_ball_top(ball);
  -- 포켓(6줄)은 분열 핀(10·11줄)보다 위라 포켓에 잡힌 공은 분열하지 않는다
  if (ball->>'pocket')::boolean then
    letters := case when level >= 5 then 0 else level + 1 end;
    x := random();
    f := plinko_fever_odds(level);
    if x < f then
      is_fever := true;
      prize := 'fever';
      reels := array['429', '429', '429'];
      for i in 1..40 loop
        fb := plinko_launch(floor(random() * 3)::int - 1, true, 0, p_amount, level);
        fever_balls := fever_balls || fb;
        total := total + plinko_ball_pay(fb);
        top := greatest(top, plinko_ball_top(fb));
      end loop;
    elsif x < f + 0.125 then
      prize := '777';
      win := floor(p_amount * 5)::bigint;
      reels := array['7', '7', '7'];
    elsif x < f + 0.125 + 0.25 then
      prize := 'bar';
      win := floor(p_amount * 2)::bigint;
      reels := array['BAR', 'BAR', 'BAR'];
    else
      -- 꽝: 연출용 릴. 429 둘이면 리치. 세 칸이 모두 같지는 않게
      reels := array[
        case when random() < 0.4 then '429' else syms[1 + floor(random() * 5)::int] end,
        '429',
        syms[2 + floor(random() * 4)::int]];
      if reels[1] <> '429' then reels[2] := syms[1 + floor(random() * 5)::int]; end if;
      if reels[1] = reels[2] and reels[2] = reels[3] then
        reels[3] := case when reels[3] = '404' then '200' else '404' end;
      end if;
    end if;
    total := total + win;
    pocket := jsonb_build_object('reels', to_jsonb(reels), 'fever', is_fever, 'prize', prize, 'win', win, 'refund', 0);
  end if;
  return jsonb_build_object('ball', ball, 'pocket', pocket, 'fever_balls', fever_balls,
    'payout', total, 'top_mult', top, 'fever', is_fever, 'letters', letters, 'level', level, 'vip', p_vip);
end $$;

-- plinko_drop은 시그니처·본문이 그대로라 다시 만들지 않는다 (letters는 0~5로 이어진다)

-- ============================================================
-- 권한
-- ============================================================

revoke execute on function public.plinko_gold(int, int, int)                                              from public, anon, authenticated;
revoke execute on function public.plinko_split(int, int, int)                                             from public, anon, authenticated;
revoke execute on function public.plinko_bump(int, int, int)                                              from public, anon, authenticated;
revoke execute on function public.plinko_funnel(int, int, int)                                            from public, anon, authenticated;
revoke execute on function public.plinko_bucket(int)                                                      from public, anon, authenticated;
revoke execute on function public.plinko_fever_odds(int)                                                  from public, anon, authenticated;
revoke execute on function public.plinko_path(int, int, boolean, numeric, boolean, numeric, bigint, int, boolean, int) from public, anon, authenticated;
revoke execute on function public.plinko_launch(int, boolean, numeric, bigint, int)                       from public, anon, authenticated;
revoke execute on function public.plinko_ball_pay(jsonb)                                                  from public, anon, authenticated;
revoke execute on function public.plinko_ball_top(jsonb)                                                  from public, anon, authenticated;
revoke execute on function public.plinko_resolve(bigint, int, text, boolean, int)                         from public, anon, authenticated;

update public.client_policy set min_version = '0.19.0';
