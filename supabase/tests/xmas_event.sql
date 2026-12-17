-- 로컬 전용. 날짜와 계정, 지급 내역을 마지막에 되돌린다.
begin;
do $$
declare
  uid uuid := gen_random_uuid();
  today date := (statement_timestamp() at time zone 'Asia/Seoul')::date;
  unopened jsonb := '{"available":false,"opened":false,"amount":null}';
  state jsonb;
  gift_amount integer;
  initial_chips bigint;
  test_case record;
begin
  assert (select season = 'xmas' and season_ends_at = '2026-12-27 00:00:00+09'
    from public.client_policy);
  assert (select starts_on = '2026-12-23' and ends_on = '2026-12-25'
    from public.xmas_event where singleton);

  insert into auth.users (id) values (uid);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  initial_chips := (public.ensure_player()).chips;

  for test_case in select * from (values
    (today, 'not_named'),
    (today + 1, 'not_today'),
    (today - 1, 'not_today')
  ) as cases(gift_date, expected) loop
    update public.xmas_event set starts_on = test_case.gift_date, ends_on = test_case.gift_date;
    assert public.xmas_gift_status() = unopened;
    begin
      perform public.open_xmas_gift();
      raise exception '받을 수 없는 선물이 열림';
    exception when raise_exception then
      if sqlerrm <> test_case.expected then raise; end if;
    end;
    if test_case.expected = 'not_named' then
      perform public.set_nickname('성탄 테스트');
    end if;
  end loop;
  assert (select chips = initial_chips from public.players where id = uid);

  update public.xmas_event set starts_on = today, ends_on = today + 2;
  assert public.xmas_gift_status() = jsonb_set(unopened, '{available}', 'true');
  update public.xmas_event set starts_on = today - 2, ends_on = today;
  set local role authenticated;
  assert public.xmas_gift_status() = jsonb_set(unopened, '{available}', 'true');
  state := public.open_xmas_gift();
  gift_amount := (state->>'amount')::integer;
  assert gift_amount = 12240;
  assert state = jsonb_build_object('amount', gift_amount, 'chips', initial_chips + gift_amount);
  assert public.xmas_gift_status() =
    jsonb_build_object('available', false, 'opened', true, 'amount', gift_amount);
  begin
    perform public.open_xmas_gift();
    raise exception '두 번째 선물이 열림';
  exception when raise_exception then
    if sqlerrm <> 'already_opened' then raise; end if;
  end;
  reset role;

  assert (select chips = initial_chips + gift_amount from public.players where id = uid);
  assert (select amount = gift_amount from public.xmas_gifts where player_id = uid);
  assert not exists (select 1 from public.game_results where player_id = uid);

  update public.xmas_event set starts_on = today - 1, ends_on = today - 1;
  assert public.xmas_gift_status() =
    jsonb_build_object('available', false, 'opened', true, 'amount', gift_amount);
  assert not has_table_privilege('authenticated', 'public.xmas_event', 'update');
  assert not has_table_privilege('authenticated', 'public.xmas_gifts', 'insert,update,delete');
  assert not has_function_privilege('anon', 'public.xmas_gift_status()', 'execute');
  assert not has_function_privilege('anon', 'public.open_xmas_gift()', 'execute');
end $$;
rollback;
