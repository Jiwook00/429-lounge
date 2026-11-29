"""인디언 포커 동시성 확인 (ADR-0023, 개편 ADR-0024). 로컬 DB 전용, 만든 계정·테이블은 끝에 지운다.
  python3 supabase/tests/indian_poker_race.py
각 연결이 따로 커밋되는 경합(동시 이탈, 잠금 뒤에 줄 선 늦은 행동, 중복 tick·재시도, 동시 앤티, 앤티 마감과 입장)을 본다.
"""
import concurrent.futures
import os
import subprocess
import time
import uuid

os.environ.setdefault("PGPASSWORD", "postgres")
BASE = ["psql", "-X", "-h", "127.0.0.1", "-p", "54322", "-U", "postgres", "-v", "ON_ERROR_STOP=1", "-Atq"]
fails = []


def sql(q, check=True):
    p = subprocess.run(BASE, input=q, text=True, capture_output=True)
    if p.returncode:
        if check:
            raise RuntimeError(p.stderr)
        return "ERR " + p.stderr.strip().splitlines()[0]
    return p.stdout.strip()


def rpc(u, call):
    return f"set role authenticated; set request.jwt.claim.sub = '{u}'; select {call};"


def run(calls, check=True):
    with concurrent.futures.ThreadPoolExecutor() as ex:
        return list(ex.map(lambda q: sql(q, check), calls))


def chk(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f"  ({detail})" if detail else ""))
    if not ok:
        fails.append(name)


users = [str(uuid.uuid4()) for _ in range(5)]
a, b, c, d, e = users
ids = ",".join(f"'{u}'" for u in users)
tables = []


def hand(t):
    return sql(f"select id, turn_no, phase, hand_no from ip_hands where table_id = {t} order by hand_no desc limit 1;").split("|")


def pots(t):
    return sql(f"select sum(put) || '|' || coalesce(sum(payout), -1) from ip_hand_seats where hand_id = (select max(id) from ip_hands where table_id = {t});")


try:
    sql(f"insert into auth.users(id, aud, role) select id::uuid, 'authenticated', 'authenticated' from unnest(array[{ids}]) id;"
        f"insert into players(id, name, named, chips) select id::uuid, left(id, 8), true, 1000 from unnest(array[{ids}]) id"
        f" on conflict (id) do update set named = true, chips = 1000;")
    total = lambda: int(sql(f"select sum(chips) from players where id in ({ids});"))

    def ante_all(t, us):
        hid = hand(t)[0]
        for u in us:
            sql(rpc(u, f"ip_ante({t}, {hid})->>'rejected'"))

    # 1) 사람 셋: 동시 이탈 → 남은 한 명에게 한 번만
    t = int(sql(rpc(a, "ip_create(2)->'table'->>'id'")))
    tables.append(t)
    for u in (b, c):
        sql(rpc(u, f"ip_join({t})->'me'"))
    ante_all(t, (a, b, c))
    chk("셋 다 앤티 → 딜", hand(t)[2] == "betting", hand(t)[2])
    run([rpc(a, f"ip_leave({t})->'hand'->>'phase'"), rpc(c, f"ip_leave({t})->'hand'->>'phase'")])
    put, paid = pots(t).split("|")
    chk("동시 이탈: 판돈 = 지급, 한 번만", put == paid and hand(t)[2] == "done", f"{put}/{paid}")

    # 2) 잠금 뒤에 줄 선 행동: 마감 전에 도착해도 잠금을 잡은 시각(clock_timestamp)이 마감 뒤면 받지 않는다
    sql(f"select ip_start_hand({t}, clock_timestamp());")
    sql(rpc(a, f"ip_join({t})->'me'"))
    ante_all(t, (a, b))
    sql(f"update ip_hands set turn_seat = 2, turn_started_at = clock_timestamp() - interval '18s', turn_deadline = clock_timestamp() + interval '2s'"
        f" where id = (select max(id) from ip_hands where table_id = {t});")
    h, n, _, _ = hand(t)
    with concurrent.futures.ThreadPoolExecutor() as ex:
        ex.submit(sql, f"begin; select pg_advisory_xact_lock(hashtext('ip:' || {t})); select pg_sleep(3); commit;")
        time.sleep(0.35)
        action = ex.submit(sql, rpc(b, f"ip_action({t}, {h}, {n}, 'bet', 20)->>'rejected'"), False)
        time.sleep(2)
        tick = ex.submit(sql, rpc(a, f"ip_tick({t})->'hand'->>'phase'"), False)
        r = action.result()
        tick.result()
    last = sql(f"select last_action from ip_hand_seats where hand_id = {h} and seat = 2;")
    chk("마감 뒤 잠금을 잡은 행동은 거절, 시간 초과 폴드", r == "stale_turn" and last == "timeout", f"{r} {last}")

    # 3) 중복 tick·같은 요청 재시도: 칩이 다시 빠지거나 지급되지 않는다
    before = total()
    run([rpc(u, f"ip_tick({t})->'hand'->>'phase'") for u in (a, b)])
    r = sql(rpc(b, f"ip_action({t}, {h}, {n}, 'bet', 20)->>'rejected'"))
    chk("중복 tick·재시도 뒤 칩 그대로", total() == before and r in ("stale_turn", "not_your_turn"), r)

    # 4) 동시 앤티: 같은 사람이 두 번 → 한 번만 빠짐 / 두 사람이 마지막 앤티를 동시에 → 딜은 한 번.
    #    중복 요청은 도착 순서에 따라 already_anted(딜 전) 또는 not_ante_phase(딜 뒤)
    t = int(sql(rpc(c, "ip_create(2)->'table'->>'id'")))
    tables.append(t)
    sql(rpc(e, f"ip_join({t})->'me'"))
    hid = hand(t)[0]
    before = total()
    res = run([rpc(c, f"ip_ante({t}, {hid})->>'rejected'"), rpc(c, f"ip_ante({t}, {hid})->>'rejected'"),
               rpc(e, f"ip_ante({t}, {hid})->>'rejected'"), rpc(e, f"ip_ante({t}, {hid})->>'rejected'")])
    cards = sql(f"select count(*) || '|' || count(distinct card) from ip_cards where hand_id = {hid};")
    seats = sql(f"select count(*) from ip_hand_seats where hand_id = {hid};")
    dealt = sql(f"select phase || '|' || (dealt_at is not null) from ip_hands where id = {hid};")
    chk("동시 앤티: 한 사람 한 번씩만, 딜 한 번", total() == before - 20 and res.count("") == 2
        and all(x in ("", "already_anted", "not_ante_phase") for x in res)
        and cards == "3|3" and seats == "3" and dealt == "betting|true", f"{res} {cards} {seats} {dealt}")

    # 5) 마지막 사람 앤티 마감 + 동시 입장·늦은 앤티·tick: 입장 거절, 테이블 닫힘, 칩 그대로, 다음 판 없음
    t = int(sql(rpc(d, "ip_create(1)->'table'->>'id'")))
    tables.append(t)
    hid = hand(t)[0]
    sql(f"update ip_hands set ante_deadline = clock_timestamp() + interval '0.3s' where id = {hid};")
    before = total()
    time.sleep(0.4)
    res = run([rpc(a, f"ip_join({t})->'me'->>'member'"), rpc(d, f"ip_ante({t}, {hid})->>'rejected'"),
               rpc(d, f"ip_tick({t})->'table'->>'status'"), rpc(a, f"ip_join({t})->'me'->>'member'")], False)
    status = sql(f"select status from ip_tables where id = {t};")
    members = sql(f"select count(*) from ip_members where table_id = {t} and left_at is null;")
    reason = sql(f"select left_reason from ip_members where table_id = {t} and player_id = '{d}';")
    joins_ok = [x for x in (res[0], res[3]) if not x.startswith("ERR")]
    chk("앤티 마감 → 닫힘, 동시 입장 거절, 늦은 앤티 stale_hand", status == "closed" and members == "0" and not joins_ok
        and res[1] == "stale_hand" and reason == "no_ante" and total() == before, f"{res} {status} {reason}")
    sql(f"select ip_advance({t}, clock_timestamp() + interval '1 minute');")
    chk("닫힌 테이블에 판 없음", sql(f"select count(*) from ip_hands where table_id = {t};") == "0")
finally:
    for t in tables:
        sql(f"delete from ip_tables where id = {t};", False)
    sql(f"delete from auth.users where id in ({ids});", False)

print("failures", len(fails))
raise SystemExit(1 if fails else 0)
