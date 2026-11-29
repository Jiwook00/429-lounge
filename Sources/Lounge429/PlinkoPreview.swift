import Foundation
import LoungeNet

/// 개발용: 서버 규칙(`plinko_path`, `scripts/drop_ev.py`)을 그대로 옮긴 가짜 응답 생성기. 스냅샷 장면을 만드는 데만 쓴다.
@MainActor
enum PlinkoFake {
    struct Rules {
        var forceCatch = false
        var fever = false
        /// 보드 레벨 (FEVER 공도 같은 보드)
        var level = 0
    }

    private static func sign(_ x: Int) -> Int { x > 0 ? 1 : x < 0 ? -1 : 0 }

    /// `plinko_path`: 줄마다 `dirs[r]`(없으면 난수)로 좌우를 정한다. 범퍼·깔때기는 방향이 정해져 있다.
    /// `retried`: RETRY로 다시 떨어지는 공 (포켓을 지나가고, 또 RETRY는 안 된다)
    static func path(j start: Int, row: Int, dirs: [Int], cloneDirs: [Int] = [], rules: Rules, amount: Int64,
                     used: Bool = false, retried: Bool = false, gold startGold: Double = 0,
                     rng: inout SplitMix) -> PlinkoBall {
        var r = row, j = start, js: [Int] = [], gold = startGold, usedSplit = used
        var splitRow: Int?
        var clone: PlinkoBall?
        let lv = rules.level
        func land(_ j: Int, _ d: Int, gold: Double, js: [Int], from: Int, split: Int?, clone: PlinkoBall?,
                  rng: inout SplitMix) -> PlinkoBall {
            var jf = j + d
            if jf > 12 { jf = j - 1 }
            if jf < -12 { jf = j + 1 }
            let bucket = (jf + 12) / 2
            if lv >= PlinkoTable.bonusLevel, bucket == PlinkoTable.retryBucket, !retried {
                let again = path(j: 0, row: 0, dirs: [], rules: rules, amount: amount, retried: true, gold: gold, rng: &rng)
                return PlinkoBall(from: from, js: js, bucket: bucket, gold: gold, split: split, clone: clone, retry: again)
            }
            let mult = PlinkoTable.multipliers[bucket] * (rules.fever ? PlinkoTable.feverMult : 1) + gold
            return PlinkoBall(from: from, js: js, bucket: bucket, gold: gold, mult: mult,
                              payout: Int64((Double(amount) * mult).rounded(.down)), split: split, clone: clone)
        }
        while true {
            js.append(j)
            if r == 6, j == 0, !rules.fever, !retried, rules.forceCatch {
                return PlinkoBall(from: row, js: js, bucket: nil, gold: gold, pocket: true, split: splitRow, clone: clone)
            }
            let pin = PinPos(r: r, j: j)
            if PlinkoTable.goldPins(level: lv).contains(pin) { gold += 0.3 }
            let d = PlinkoTable.bumpPins(level: lv).contains(pin) ? sign(j)
                : PlinkoTable.funnelPins(level: lv).contains(pin) ? -sign(j)
                : r < dirs.count ? dirs[r] : (Bool.random(using: &rng) ? 1 : -1)
            if PlinkoTable.splitPins(level: lv).contains(pin), !usedSplit {
                usedSplit = true
                splitRow = r
                if r == 11 {
                    // 마지막 줄에서 갈라진 공은 그 핀 한 점(from 11, js [j])에서 반대쪽 칸으로 바로 (서버와 같은 모양)
                    clone = land(j, -d, gold: gold, js: [j], from: 11, split: nil, clone: nil, rng: &rng)
                } else {
                    clone = path(j: j - d, row: r + 1, dirs: Array(repeating: 0, count: r + 1) + cloneDirs, rules: rules,
                                 amount: amount, used: true, retried: retried, gold: gold, rng: &rng)
                }
            }
            if r == 11 {
                return land(j, d, gold: gold, js: js, from: row, split: splitRow, clone: clone, rng: &rng)
            }
            r += 1
            j += d
        }
    }

    static func launch(lane: Int, dirs: [Int], cloneDirs: [Int] = [], rules: Rules = Rules(), amount: Int64,
                       rng: inout SplitMix) -> PlinkoBall {
        lane == 0
            ? path(j: 0, row: 0, dirs: dirs, cloneDirs: cloneDirs, rules: rules, amount: amount, rng: &rng)
            : path(j: lane, row: 1, dirs: dirs, cloneDirs: cloneDirs, rules: rules, amount: amount, rng: &rng)
    }

    /// 조건에 맞는 한 판이 나올 때까지 시드를 바꿔 가며 뽑는다 (장면을 고정하기 위해).
    /// `prize`: 포켓에 잡혔을 때의 결과 (nil이면 꽝). `level`: 이 판의 보드 레벨, 이 판 뒤 글자는 규칙대로 정한다
    static func drop(player: Player, lane: Int, amount: Int64 = 100, grade: PlinkoDrop.Grade = .none,
                     forceCatch: Bool = false, reels: [String]? = nil, prize: PlinkoPocket.Prize? = nil,
                     level: Int = 0, vip: Bool = false,
                     matching: (PlinkoBall) -> Bool = { _ in true }) -> PlinkoDrop {
        var seed: UInt64 = 429
        while true {
            seed += 1
            var rng = SplitMix(seed: seed)
            let dirs = (0..<12).map { _ in Bool.random(using: &rng) ? 1 : -1 }
            let cloneDirs = (0..<12).map { _ in Bool.random(using: &rng) ? 1 : -1 }
            let ball = launch(lane: lane, dirs: dirs, cloneDirs: cloneDirs, rules: Rules(forceCatch: forceCatch, level: level),
                              amount: amount, rng: &rng)
            guard matching(ball) else { continue }
            var total = ball.totalPayout
            var top = ball.topMult
            var pocket: PlinkoPocket?
            var feverBalls: [PlinkoBall] = []
            var letters = level
            if ball.pocket {
                // 포켓마다(FEVER 포함) 한 칸, BONUS는 다음 포켓에서 0
                letters = level >= PlinkoTable.bonusLevel ? 0 : level + 1
                switch prize {
                case .fever:
                    for _ in 0..<40 {
                        let l = Int.random(in: -1...1, using: &rng)
                        let fb = launch(lane: l, dirs: [], rules: Rules(fever: true, level: level), amount: amount, rng: &rng)
                        feverBalls.append(fb)
                        total += fb.totalPayout
                        top = max(top, fb.topMult)
                    }
                    pocket = PlinkoPocket(reels: ["429", "429", "429"], fever: true, prize: .fever)
                case .seven, .bar:
                    let win = amount * (prize == .seven ? 5 : 2)
                    total += win
                    pocket = PlinkoPocket(reels: prize == .seven ? ["7", "7", "7"] : ["BAR", "BAR", "BAR"],
                                          fever: false, prize: prize, win: win)
                case nil:
                    pocket = PlinkoPocket(reels: reels ?? ["429", "429", "7"], fever: false)
                }
            }
            let after = Player(id: player.id, name: player.name, chips: player.chips - amount + total)
            return PlinkoDrop(ball: ball, pocket: pocket, feverBalls: feverBalls, payout: total,
                              topMult: top, fever: prize == .fever && ball.pocket, lane: lane, power: 500, grade: grade,
                              amount: amount, letters: letters, level: level, vip: vip, player: after)
        }
    }
}

extension PlinkoTable {
    /// 스냅샷용: 서버 응답을 받은 것처럼 공을 띄운다
    func preview(drop d: PlinkoDrop) { receive(d) }

    /// 스냅샷용: 파워를 모으는 중인 화면
    func previewCharging(power: Int) {
        fixedPower = power
        charging = true
    }
}
