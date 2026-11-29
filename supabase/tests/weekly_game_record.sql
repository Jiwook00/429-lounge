-- 로컬 전용. 기존 정산 원본을 포함한 모든 변경은 마지막에 되돌린다.
begin;
delete from slot_spins;
delete from roulette_bets;
delete from plinko_drops;
do $$
declare
  u uuid := gen_random_uuid();
  v uuid := gen_random_uuid();
  monday timestamptz := date_trunc('week', now() at time zone 'Asia/Seoul') at time zone 'Asia/Seoul';
  room text := 'REC49';
  rid bigint;
begin
  insert into rooms(code) values(room) on conflict do nothing;
  insert into auth.users(id) values(u),(v);
  insert into players(id,name) values(u,'기록테스트가'),(v,'기록테스트나')
    on conflict(id) do update set name = excluded.name;
  insert into slot_spins(player_id, amount, reels, multiplier, payout, created_at) values
    (u,100,'{}',429,42900,monday - interval '1 microsecond'),
    (v,100,'{}',1,100,monday);
  assert not exists(select from weekly_game_record('slot')), '주 경계와 본전';
  insert into slot_spins(player_id, amount, reels, multiplier, payout, created_at) values
    (u,100,'{}',2,200,monday);
  assert exists(select from weekly_game_record('slot') where name='기록테스트가' and payout=200), '첫 승리';
  insert into slot_spins(player_id, amount, reels, multiplier, payout, created_at) values
    (v,10,'{}',20,200,now());
  assert exists(select from weekly_game_record('slot') where name='기록테스트가'), '동률 먼저 정산';
  insert into roulette_rounds(room_code,bet_closes_at,next_at,result,settled_at)
    values(room,monday,now(),0,monday) returning id into rid;
  insert into roulette_bets(round_id,room_code,player_id,spot,amount,golden,payout)
    values(rid,room,u,'red',200,false,200),(rid,room,u,'odd',100,true,0);
  assert not exists(select from weekly_game_record('roulette')), '무효';
  insert into roulette_rounds(room_code,bet_closes_at,next_at,result,settled_at)
    values(room,monday,now(),1,monday) returning id into rid;
  insert into roulette_bets(round_id,room_code,player_id,spot,amount,golden,payout,created_at)
    values(rid,room,u,'red',100,false,200,monday-interval '1 second'),
          (rid,room,u,'odd',100,true,200,monday-interval '1 second'),
          (rid,room,u,'black',50,false,0,monday-interval '1 second');
  assert exists(select from weekly_game_record('roulette') where payout=400 and stake=150 and golden=1), '복수 베팅 및 정산 시각';
  insert into plinko_drops(player_id,amount,golden,lane,power,grade,top_mult,payout,result)
    values(u,100,true,0,100,'none',0,20,'{"pocket":{"refund":20}}');
  assert not exists(select from weekly_game_record('plinko')), '황금 칩 환급만 받은 판';
  assert not has_function_privilege('anon','weekly_game_record(text)','execute'), '익명 권한';
end $$;
set local role authenticated;
select * from weekly_game_record('roulette');
rollback;
