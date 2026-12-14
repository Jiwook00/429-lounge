-- 로컬 전용. 관리자 설정과 테스트 회원은 마지막에 되돌린다.
begin;
do $$
declare
  inviter uuid := gen_random_uuid();
  guest uuid := gen_random_uuid();
  other_guest uuid := gen_random_uuid();
  code text;
  state jsonb;
  expected text;
  candidate text;
begin
  insert into auth.users (id) values (inviter), (guest), (other_guest);
  perform set_config('request.jwt.claim.sub', inviter::text, true);
  perform ensure_player();
  perform set_nickname('초대 테스트 가');
  assert not (invite_status()->>'active')::boolean, '초기 비공개';
  update invite_event set enabled = true;
  state := invite_status();
  code := state->>'code';
  assert code ~ '^[A-F0-9]{12}$', '발급 형식';
  assert invite_status()->>'code' = code, '동일 코드 재발급';
  assert (state->>'inviter_reward')::integer = 10000 and (state->>'invitee_reward')::integer = 10000;

  expected := 'self_invite';
  begin
    perform redeem_invite(code);
    raise exception '자기 코드가 수락됨';
  exception when raise_exception then
    if sqlerrm <> expected then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', guest::text, true);
  perform ensure_player();
  assert invite_status()->>'code' is null, '손님은 코드 발급 전';
  foreach expected in array array['invalid_invite_code', 'invite_unavailable'] loop
    candidate := case when expected = 'invalid_invite_code' then '잘못된 코드' else code end;
    update invite_event set enabled = (expected <> 'invite_unavailable');
    begin
      perform redeem_invite(candidate);
      raise exception '잘못된 입력이 수락됨';
    exception when raise_exception then
      if sqlerrm <> expected then raise; end if;
    end;
  end loop;

  update invite_event set enabled = true;
  state := redeem_invite(' ' || lower(code) || ' ');
  assert state->>'status' = 'pending';
  assert (state->'player'->>'chips')::bigint = 1000;
  assert (select chips from players where id = inviter) = 1000;
  begin
    perform redeem_invite(code);
    raise exception '두 번째 입력이 수락됨';
  exception when raise_exception then
    if sqlerrm <> 'invite_already_used' then raise; end if;
  end;
  begin
    perform set_nickname('초대 테스트 가');
    raise exception '중복 닉네임이 수락됨';
  exception when raise_exception then
    if sqlerrm <> 'nickname_taken' then raise; end if;
  end;
  assert (set_nickname('초대 테스트 나')).chips = 11000;
  assert (set_nickname('초대 테스트 다시')).chips = 11000;
  assert (select chips from players where id = inviter) = 11000;
  assert invite_status()->>'status' = 'paid';
  assert (invite_status()->>'received_reward')::integer = 10000;

  perform set_config('request.jwt.claim.sub', other_guest::text, true);
  perform ensure_player();
  assert redeem_invite(code)->>'status' = 'pending';
  update invite_event set enabled = false, inviter_reward = 123, invitee_reward = 456;
  assert (set_nickname('초대 테스트 다')).chips = 1000, '꺼져 있는 동안 지급 정지';
  assert (select chips from players where id = inviter) = 11000, '기존 지급 보존';
  update invite_event set enabled = true, ends_at = clock_timestamp() - interval '1 second';
  assert not (invite_status()->>'active')::boolean, '종료 시각 이후 지급 정지';
  assert (select chips from players where id = other_guest) = 1000;
  update invite_event set ends_at = null;
  state := invite_status();
  assert state->>'status' = 'paid';
  assert (state->>'invitee_reward')::integer = 456;
  assert (state->>'received_reward')::integer = 456;
  assert (select chips from players where id = other_guest) = 1456;
  assert (select chips from players where id = inviter) = 11123;

  perform set_config('request.jwt.claim.sub', inviter::text, true);
  state := invite_status();
  assert (state->>'invited_count')::bigint = 2;
  assert (state->>'earned_reward')::bigint = 10123;
  assert not exists (select 1 from game_results where player_id in (inviter, guest, other_guest));
  assert not has_table_privilege('authenticated', 'invite_codes', 'select');
  assert not has_table_privilege('authenticated', 'invite_event', 'update');
  assert not has_table_privilege('authenticated', 'invite_claims', 'insert');
  assert not has_function_privilege('anon', 'redeem_invite(text)', 'execute');
  assert not has_function_privilege('anon', 'invite_status()', 'execute');
end $$;
rollback;
