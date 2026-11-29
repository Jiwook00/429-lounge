#!/usr/bin/env python3
"""429 드롭 환수율 계산기 (ADR-0018, ADR-0019, ADR-0026).

공이 서로 영향을 주지 않으므로 (줄, 칸, 분열 여부, 재시도 여부) 위의 DP로 공 하나의 기대값을 정확히 계산한다.
B·O·N·U·S 글자(보드 레벨 0~5)는 포켓 사이에만 바뀌는 상태다. 레벨마다 핀이 다르므로 레벨별로 DP를 돌리고,
포켓 사이 구간의 장기 비율(레벨마다 포켓까지 기대 공 수 = 1 / 포켓 확률)로 평균을 낸다.
`--mc N`을 주면 같은 규칙으로 공 N개를 레벨까지 이어서 굴려 DP와 비교하고 결과 분포를 찍는다.
수치를 바꾸면 서버 마이그레이션(`plinko_*`)과 docs/chip-economy.md도 같이 고친다.

    python3 scripts/drop_ev.py            # 레벨 × 등급 표 (평소 / VIP HOUR), 금액 바꾸기 전략
    python3 scripts/drop_ev.py --mc 300000
"""
from functools import lru_cache
import random
import sys

ROWS = 12                       # 핀 줄 수. 줄 r에는 핀 r+3개, 칸 번호 j는 -(r+2)..(r+2) 짝수 간격
BUCKETS = [16, 5, 2, 1.5, 0.8, 0.5, 0.3, 0.5, 0.8, 1.5, 2, 5, 16]  # 건 칩 포함 배수
GOLD_BONUS = 0.3                # 골드 핀: 맞은 공의 최종 배수 +0.3


def pair(r, j):
    return {(r, j), (r, -j)}


# 보드 레벨(= 켜진 글자 수)마다 더해지는 핀. 레벨이 오르면 앞 레벨 핀에 더해진다.
# FEVER 공도 그 판의 보드 그대로 (ADR-0026). 포켓만 FEVER 공을 잡지 않는다.
STAGES = [
    {'gold': pair(8, 4), 'split': pair(10, 8)},  # 기본
    {'gold': pair(8, 8)},                         # B
    {'split': pair(11, 9)},                       # O: 파란 분열
    {'bump': pair(10, 10)},                       # N: 초록 범퍼 (바깥으로)
    {'gold': pair(7, 7)},                         # U
    {'funnel': pair(4, 2), 'retry': {6}},         # S = BONUS: 깔때기 (안쪽으로) + 가운데 칸 RETRY
]
LABELS = ['기본', 'B', 'BO', 'BON', 'BONU', 'BONUS']
LEVELS = len(STAGES)            # 0~5. 5(BONUS)는 다음 포켓에서 0으로
POCKET = (6, 0)                 # 스타트 포켓. 첫 공만 잡는다 (FEVER 공·RETRY 공은 지나간다)
POCKET_CATCH = {'none': 0.0700, 'good': 0.0730, 'perfect': 0.0761}  # 등급별 포켓이 공을 잡을 확률
VIP_CATCH = 0.0424              # VIP HOUR(황금 칩 유효 시간)엔 포켓 입구가 이만큼 넓다
FEVER_ODDS = [1 / 12, 1 / 12, 1 / 11, 1 / 11, 1 / 10, 1 / 4]  # 레벨별 포켓 → FEVER(429 429 429)
PRIZES = [(1 / 8, 5), (1 / 4, 2)]  # 포켓 → 777 ×5, BAR BAR BAR ×2 (FEVER가 아닐 때의 확률이 아니라 전체 확률)
FEVER_BALLS = 40
FEVER_MULT = 1.5
STAKES = [10, 50, 100, 200]
# 레인: 왼쪽·오른쪽 레인 공은 입구 가이드 핀(0, ±2)에 맞아 안쪽 (1, ∓1)로 간다.
# 가운데 레인 공은 (0, 0)에서 무작위. 그래서 세 레인의 기대값이 같다. RETRY 공은 가운데 레인에서 다시 떨어진다.
LANES = {'L': [(-1, 1.0)], 'C': [(-1, 0.5), (1, 0.5)], 'R': [(1, 1.0)]}


def sign(x):
    return (x > 0) - (x < 0)


def pins(level):
    keys = ('gold', 'split', 'bump', 'funnel', 'retry')
    return {k: set().union(*(s.get(k, set()) for s in STAGES[:level + 1])) for k in keys}


def final_bucket(j, d):
    jf = j + d
    if jf > 12:
        jf = j - 1
    if jf < -12:
        jf = j + 1
    return (jf + 12) // 2


def directions(p, r, j):
    """핀에서 공이 갈 방향과 확률. 범퍼는 바깥, 깔때기는 안쪽으로 정해져 있다."""
    if (r, j) in p['bump']:
        return [(sign(j), 1.0)]
    if (r, j) in p['funnel']:
        return [(-sign(j), 1.0)]
    return [(1, 0.5), (-1, 0.5)]


def solver(fever, catch, pocket_value, level):
    p = pins(level)
    mult = FEVER_MULT if fever else 1

    @lru_cache(None)
    def V(r, j, split_used, retried):
        """(r, j) 핀에 닿은 공 하나의 (기대 배수, 칸에 떨어지는 공 수 기대값). 골드는 공 수에 곱해 더한다."""
        if (r, j) == POCKET and not fever and not retried and catch > 0:
            v, c = bounce(r, j, split_used, retried)
            return (catch * pocket_value + (1 - catch) * v, (1 - catch) * c)
        return bounce(r, j, split_used, retried)

    def land(j, d, retried):
        b = final_bucket(j, d)
        if b in p['retry'] and not retried:
            return start(True)
        return (BUCKETS[b] * mult, 1.0)

    def child(r, j, d, s, retried):
        if r == ROWS - 1:
            return land(j, d, retried)
        return V(r + 1, j + d, s, retried)

    def bounce(r, j, s, retried):
        if (r, j) in p['split'] and not s:
            a, b = child(r, j, 1, True, retried), child(r, j, -1, True, retried)
            val, cnt = a[0] + b[0], a[1] + b[1]
        else:
            val = cnt = 0.0
            for d, q in directions(p, r, j):
                x = child(r, j, d, s, retried)
                val, cnt = val + q * x[0], cnt + q * x[1]
        if (r, j) in p['gold']:
            val += GOLD_BONUS * cnt
        return (val, cnt)

    @lru_cache(None)
    def start(retried, lane='C'):
        val = cnt = 0.0
        for j, q in LANES[lane]:
            x = V(1, j, False, retried)
            val, cnt = val + q * x[0], cnt + q * x[1]
        return (val, cnt)

    @lru_cache(None)
    def reach(r, j):
        if (r, j) == POCKET:
            return 1.0
        if r >= POCKET[0]:
            return 0.0
        return sum(q * reach(r + 1, j + d) for d, q in directions(p, r, j))

    def lane(name):
        return start(False, name)[0]

    lane.reach = sum(q * reach(1, j) for j, q in LANES['C'])
    return lane


def fever_ball(level):
    lane = solver(True, 0, 0, level)
    return sum(lane(n) for n in LANES) / len(LANES)


def pocket_value(level):
    f = FEVER_ODDS[level]
    return f * FEVER_BALLS * fever_ball(level) + sum(q * m for q, m in PRIZES)


def catch_of(grade, vip):
    return POCKET_CATCH[grade] + (VIP_CATCH if vip else 0)


def by_level(grade='none', vip=False, lane='C'):
    q = catch_of(grade, vip)
    return [solver(False, q, pocket_value(lv), lv)(lane) for lv in range(LEVELS)]


def level_share(grade='none', vip=False):
    """포켓 사이 구간의 레벨 비율(공 수 기준). 포켓마다 한 칸, BONUS(5)는 0으로."""
    q = catch_of(grade, vip)
    raw = [1 / (solver(False, q, 0, lv).reach * q) for lv in range(LEVELS)]
    return [x / sum(raw) for x in raw], raw


def flat(grade='none', vip=False, lane='C'):
    share, _ = level_share(grade, vip)
    return sum(s * r for s, r in zip(share, by_level(grade, vip, lane)))


def strategy(stakes, grade='none', vip=False):
    """레벨마다 다른 금액을 걸 때의 환수율 (칩 가중)."""
    r, (s, _) = by_level(grade, vip), level_share(grade, vip)
    return sum(s[k] * stakes[k] * r[k] for k in range(LEVELS)) / sum(s[k] * stakes[k] for k in range(LEVELS))


def monte_carlo(n, grade='none', vip=False, seed=429):
    """공 n개를 레벨을 이어 가며 굴린다. 반환: 공마다 (레벨, 지급 배수)."""
    rnd = random.Random(seed)
    catch = catch_of(grade, vip)
    level = 0

    def ball(p, r, j, fever, gold, split_used, retried, mult):
        """공 하나(분열·RETRY 포함)를 굴려 (지급, 포켓에 잡혔는지)."""
        pay = 0.0
        while True:
            if (r, j) == POCKET and not fever and not retried and rnd.random() < catch:
                return pay, True
            if (r, j) in p['gold']:
                gold += GOLD_BONUS
            ds = directions(p, r, j)
            d = ds[0][0] if len(ds) == 1 else (1 if rnd.random() < 0.5 else -1)
            if (r, j) in p['split'] and not split_used:
                split_used = True
                if r == ROWS - 1:
                    pay += finish(p, j, -d, fever, gold, retried, mult)
                else:
                    pay += ball(p, r + 1, j - d, fever, gold, True, retried, mult)[0]
            if r == ROWS - 1:
                return pay + finish(p, j, d, fever, gold, retried, mult), False
            r, j = r + 1, j + d

    def finish(p, j, d, fever, gold, retried, mult):
        b = final_bucket(j, d)
        if b in p['retry'] and not retried:
            start = rnd.choice([-1, 1])
            return ball(p, 1, start, fever, gold, False, True, mult)[0]
        return BUCKETS[b] * mult + gold

    out = []
    for _ in range(n):
        lv = level
        p = pins(lv)
        pay, caught = ball(p, 1, rnd.choice([-1, 1]), False, 0.0, False, False, 1)
        if caught:
            x = rnd.random()
            f = FEVER_ODDS[lv]
            if x < f:
                for _ in range(FEVER_BALLS):
                    lane = rnd.choice('LCR')
                    js, ps = zip(*LANES[lane])
                    pay += ball(p, 1, rnd.choices(js, ps)[0], True, 0.0, False, False, FEVER_MULT)[0]
            else:
                x -= f
                for q, m in PRIZES:
                    if x < q:
                        pay += m
                        break
                    x -= q
            level = 0 if lv == LEVELS - 1 else lv + 1
        out.append((lv, pay))
    return out


if __name__ == '__main__':
    share, lens = level_share()
    print('레벨 비율 ' + '  '.join(f'{LABELS[k]} {s * 100:.1f}%' for k, s in enumerate(share))
          + f'  | BONUS 한 바퀴 공 {sum(lens):.0f}개, BONUS 평균 {lens[-1]:.0f}발')
    for vip in (False, True):
        print('VIP HOUR' if vip else '평소')
        for g in POCKET_CATCH:
            rows = by_level(g, vip)
            print(f'  {g:<8} ' + '  '.join(f'{LABELS[k]} {v * 100:6.2f}%' for k, v in enumerate(rows))
                  + f'  | 같은 금액 {flat(g, vip) * 100:6.2f}%  (레인 L {flat(g, vip, "L") * 100:.2f}%)')
    print('FEVER 한 번 ' + '  '.join(f'{LABELS[k]} {FEVER_BALLS * fever_ball(k):.1f}배' for k in range(LEVELS)))
    lo, hi = STAKES[0], STAKES[-1]
    print(f'금액 바꾸기: {lo} → BONUS {hi} {strategy([lo] * 5 + [hi]) * 100:.2f}%, '
          f'{lo} → BONU부터 {hi} {strategy([lo] * 4 + [hi, hi]) * 100:.2f}%, '
          f'50 → BONUS {hi} {strategy([50] * 5 + [hi]) * 100:.2f}%')
    if '--mc' in sys.argv:
        n = int(sys.argv[sys.argv.index('--mc') + 1])
        for vip in (False, True):
            res = monte_carlo(n, vip=vip)
            pays = [p for _, p in res]
            bands = [(0, 0.5), (0.5, 1), (1, 1.5), (1.5, 4), (4, 10), (10, 1e9)]
            dist = '  '.join(f'{lo:g}~{hi:g} {sum(lo <= p < hi for p in pays) / n * 100:.1f}%'.replace('~1e+09', '+')
                             for lo, hi in bands)
            print(f'MC {"VIP" if vip else "평소"} 가운데 {sum(pays) / n * 100:6.2f}%  {dist}')
            per = [[p for lv, p in res if lv == k] for k in range(LEVELS)]
            print('   레벨별 ' + '  '.join(f'{LABELS[k]} {sum(x) / max(1, len(x)) * 100:.1f}%' for k, x in enumerate(per)))
