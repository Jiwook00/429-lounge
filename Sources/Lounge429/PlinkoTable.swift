import Foundation
import LoungeNet
import Observation

/// 효과음 신호. 테이블이 틱마다 내보내고, 소리는 `GameAudio`가 낸다
enum PlinkoSound: Equatable {
    case launch, good, perfect
    case pin(row: Int, x: Int), gold(x: Int), split
    case lose(x: Int), win(mult: Double, x: Int), big, max
    case pocket, reelTick, reelStop, reach, fever, letter
    /// BONUS 진입 (429 모티프 팡파레), 777·BAR 당첨, RETRY 칸
    case bonus, prize(seven: Bool), retry
    case chargeStart, chargeLevel(Int), chargeStop
}

/// 화면 색 이름 (뷰가 `Theme` 토큰으로 바꾼다)
enum PlinkoTone: Equatable {
    case cream, gold, goldLight, neon, cyan, muted, dim, green
}

/// 핀 좌표: 줄 r, 칸 j (x = 가운데 + j × 11pt)
struct PinPos: Hashable {
    let r: Int
    let j: Int
}

/// 429 드롭 테이블 (ADR-0018, ADR-0019, ADR-0026). 서버가 정한 경로를 60ms 틱(칸마다 3틱)으로 재생한다.
/// 결과와 지갑은 서버가 정하고, 화면의 지갑·지급 표시·전광판은 공이 칸에 닿을 때 반영한다.
@MainActor @Observable
final class PlinkoTable {
    // MARK: 보드 기하 (pt). 팝오버 폭 340 안에 들어가는 308 × 249 안쪽 영역
    static let width = 308
    static let height = 249
    static let cx = 154
    /// 핀 가로 간격 (같은 줄 이웃 핀 사이). x = cx + j × 11
    static let hStep = 22
    static let vStep = 17
    static let top = 30
    static let bucketY = top + 11 * vStep + 12
    static let maxBalls = 5
    static let stakes: [Int64] = [10, 50, 100, 200]
    static let multipliers: [Double] = [16, 5, 2, 1.5, 0.8, 0.5, 0.3, 0.5, 0.8, 1.5, 2, 5, 16]
    static let bucketLabels = ["16", "5", "2", "1.5", ".8", ".5", ".3", ".5", ".8", "1.5", "2", "5", "16"]
    /// FEVER 공은 배수 ×1.5 (서버 `plinko_path`와 같다)
    static let feverMult = 1.5
    /// ×1.5 한 배수 (2.25는 칸에 안 들어가 2.3으로 줄여 쓴다)
    static let feverLabels = ["24", "7.5", "3", "2.3", "1.2", ".75", ".45", ".75", "1.2", "2.3", "3", "7.5", "24"]
    /// B·O·N·U·S = 보드 레벨 (ADR-0026). 포켓마다(FEVER 포함) 한 글자 켜지며 핀이 늘고, 다 켜지면 BONUS(다음 포켓까지)
    static let letterChars = ["B", "O", "N", "U", "S"]
    static let bonusLevel = 5
    /// BONUS 보드의 RETRY 칸 (가운데 ×0.3)
    static let retryBucket = 6
    private static func pair(_ r: Int, _ j: Int) -> Set<PinPos> { [PinPos(r: r, j: -j), PinPos(r: r, j: j)] }
    /// 레벨마다 새로 생기는 핀 (서버·`scripts/drop_ev.py`의 STAGES와 같다). 앞 레벨 핀에 더해진다
    static let goldByLevel: [Set<PinPos>] = [pair(8, 4), pair(8, 8), [], [], pair(7, 7), []]
    static let splitByLevel: [Set<PinPos>] = [pair(10, 8), [], pair(11, 9), [], [], []]
    /// 범퍼: 맞으면 무조건 바깥으로 (N)
    static let bumpByLevel: [Set<PinPos>] = [[], [], [], pair(10, 10), [], []]
    /// 깔때기: 맞으면 무조건 안쪽으로 (S = BONUS)
    static let funnelByLevel: [Set<PinPos>] = [[], [], [], [], [], pair(4, 2)]
    private static func upTo(_ list: [Set<PinPos>], _ level: Int) -> Set<PinPos> {
        list.prefix(max(0, level) + 1).reduce([]) { $0.union($1) }
    }
    static func goldPins(level: Int) -> Set<PinPos> { upTo(goldByLevel, level) }
    static func splitPins(level: Int) -> Set<PinPos> { upTo(splitByLevel, level) }
    static func bumpPins(level: Int) -> Set<PinPos> { upTo(bumpByLevel, level) }
    static func funnelPins(level: Int) -> Set<PinPos> { upTo(funnelByLevel, level) }
    static let pocketPin = PinPos(r: 6, j: 0)
    static let reelSymbols = ["429", "7", "BAR", "200", "404"]
    static let tickInterval = Duration.milliseconds(60)

    static func x(_ j: Int) -> Int { cx + j * hStep / 2 }
    static func y(_ r: Int) -> Int { top + r * vStep }

    // MARK: 화면 상태
    var stake: Int64 = 50
    var useGolden = false
    var lane = 0
    var auto = false {
        didSet { if auto { lastAutoAt = .now } }
    }
    private(set) var message: String?
    private(set) var tick = 0
    private(set) var balls: [SimBall] = []
    private(set) var pinFlash: [PinPos: Flash] = [:]
    private(set) var bucketFlash: [Int: BucketFlash] = [:]
    private(set) var pops: [Pop] = []
    private(set) var coins: [Coin] = []
    private(set) var banner: Banner?
    private(set) var beam: Beam?
    private(set) var reel: Reel?
    private(set) var fever: FeverRun?
    /// 화면의 B·O·N·U·S 글자 수 = 보드 레벨 (0~5). 서버 값은 응답에 먼저 오지만 포켓 릴이 멈출 때(FEVER면 FEVER가 끝날 때) 켠다
    private(set) var letters = 0
    /// 방금 켜진 글자 (반짝임용): 몇 번째 글자, 언제까지
    private(set) var letterFlash: (index: Int, until: Int)?
    /// BONUS 진입 연출이 시작된 틱 (B→O→N→U→S 두 바퀴)
    private(set) var bonusEnterAt: Int?
    /// BONUS가 끝나 글자가 S→U→N→O→B로 6틱마다 꺼지는 중: 몇 개에서, 언제부터
    private(set) var lettersOff: (from: Int, start: Int)?
    /// RETRY 칸이 반짝이며 생기는 동안
    private(set) var retrySparkleUntil = -1
    /// VIP HOUR (황금 칩 유효 시간): 포켓 입구가 넓다. 뷰가 넣어 준다
    var vip = false
    /// 이 화면에 들어온 뒤 순이익 (건 칩을 뺀 값). 화면에는 안 보인다 (손익을 띄우면 그만두게 돼서 뺐다). `--table plinko-live` 확인용
    private(set) var sessionNet: Int64 = 0
    private(set) var streak = 0
    var charging = false
    /// 누른 이벤트의 시각 (뗀 이벤트 시각과 비교해 보낼 파워를 정한다)
    private(set) var pressedAt: Date?
    /// 누른 순간의 지금 시계 (게이지 그리기용). 이벤트 시각은 시계 기준이 달라 화면 시각과 바로 비교하면 안 된다
    @ObservationIgnored private var pressedWall: Date?
    private(set) var lastPower = 500
    private(set) var gradeShown: PlinkoDrop.Grade = .none
    private(set) var gradeUntil = -1
    private(set) var perfectUntil = -1
    private var shakeUntil = -1
    /// 스냅샷용: 눌러서 모으는 중인 파워를 고정
    var fixedPower: Int?
    /// 동작 줄이기: 흔들림·배경 점멸 끔
    var reduced = false

    struct SimBall: Identifiable {
        let id: Int
        let drop: Int
        /// 지나는 핀 (옆 레인이면 첫 칸이 가이드 핀)
        let stops: [PinPos]
        let originX: Int
        let originY: Int
        let fromTop: Bool
        let source: PlinkoBall
        let fever: Bool
        let grade: PlinkoDrop.Grade
        /// 서버가 이 공에 쓴 보드 레벨 (FEVER 공도 그 판의 레벨)
        let level: Int
        var seg = 0
        var sub = 0
        var trail: [(x: Int, y: Int)] = []
        var goldHits = 0
        var split = false
        var done = false
        var isPocket: Bool { source.pocket }
        var golden: Bool { goldHits > 0 || fever }
        /// 지금 어느 줄에 있나 (포켓 열림 판정)
        var row: Int { stops.isEmpty ? 12 : stops[min(max(seg - 1, 0), stops.count - 1)].r }
    }

    struct Flash { let until: Int; let tone: PlinkoTone }
    struct BucketFlash { let until: Int; let tier: Tier }
    struct Pop: Identifiable { let id: Int; let x: Int; let y: Int; let text: String; let tone: PlinkoTone; let born: Int }
    struct Coin: Identifiable { let id: Int; var x: Double; var y: Double; var vx: Double; var vy: Double; let born: Int }
    struct Banner { let kind: Kind; let until: Int; let big: String; let sub: String; enum Kind { case big, max, fever, feverEnd, bonus } }
    struct Beam { let x: Int; let until: Int }
    struct Reel {
        let start: Int
        let result: [String]
        let stops: [Int]
        let fever: Bool
        let reach: Bool
        let drop: Int
        var doneAt: Int?
        let prize: PlinkoPocket.Prize?
        let win: Int64
        /// 이 포켓으로 BONUS가 켜졌다 / 끝났다
        let bonusStart: Bool
        let bonusEnd: Bool
    }
    struct FeverRun {
        var total: Int64 = 0
        var spawned = 0
        let n: Int
        var next: Int
        let drop: Int
        var endAt: Int?
        /// FEVER가 끝나면 켤 글자 수 (0이면 BONUS가 끝나 모아 둔 글자가 꺼진다)
        let nextLetters: Int
    }
    enum Tier: Equatable { case lose, win, big, max }

    /// 서버 응답 하나(공 하나)의 진행. 지갑에 아직 안 보인 지급액을 들고 있다
    private struct DropRec {
        let id: Int
        let response: PlinkoDrop
        var unlanded: Int64
        var liveBalls = 0
        var reelPending: Bool
        var feverPending: Bool
        var feverLeft: Int
        /// 이번 판 손익에서 건 칩을 이미 뺐나 (그 판의 첫 결과 때 한 번만)
        var charged = false
    }

    private struct Request {
        let amount: Int64
        let lane: Int
        let power: Int
        let golden: Bool
    }

    // MARK: 내부
    private let store: LoungeStore
    private var drops: [DropRec] = []
    private var queue: [Request] = []
    @ObservationIgnored private var pumping = false
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var driver: Task<Void, Never>?
    @ObservationIgnored private var lastAutoAt = Date.distantPast
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var reelQueue: [Int] = []
    /// RETRY 칸에 떨어져 잠깐 뒤 가운데 레인 위에서 다시 떨어질 공
    private var retries: [(at: Int, spawn: PlinkoBallSpawn, goldHits: Int)] = []
    @ObservationIgnored private var pinSounds = 0
    @ObservationIgnored private var rng: SplitMix

    /// 개발용 로그 (`--table plinko-live`가 착지·릴·FEVER를 줄로 찍는다)
    var log: ((String) -> Void)?

    /// 소리 신호를 받는 쪽 (뷰가 `GameAudio`에 연결)
    var onSound: ((PlinkoSound) -> Void)?

    init(store: LoungeStore, seed: UInt64? = nil) {
        self.store = store
        rng = SplitMix(seed: seed ?? UInt64.random(in: 1...UInt64.max))
    }

    // MARK: - 입력

    /// 칩 표시: 서버가 이미 반영한 지갑에서 아직 닿지 않은 지급액을 뺀다. 보낸 판의 건 칩은 바로 뺀다
    func shown(chips: Int) -> Int {
        let held = drops.reduce(Int64(0)) { $0 + $1.unlanded }
        let charge = queue.reduce(Int64(0)) { $0 + ($1.golden ? 0 : $1.amount) }
        return chips - Int(held) - Int(charge)
    }

    /// 떠 있는 공 수 (분열·FEVER 공은 한 판으로 센다). 최대 5
    var playingRecordAnimation: Bool { !queue.isEmpty || !drops.isEmpty }

    var inFlight: Int { queue.count + drops.filter { $0.liveBalls > 0 || $0.reelPending }.count }
    var feverActive: Bool { fever != nil || drops.contains { $0.feverPending } }

    func blockReason(chips: Int, golden: Int) -> String? {
        if feverActive { return "FEVER 중 · 자동으로 쏟아져요" }
        if inFlight >= Self.maxBalls { return "공 5/5 · 잠깐만요" }
        let useG = useGolden && golden > 0
        if !useG, shown(chips: chips) < Int(stake) { return "칩이 모자라요" }
        return nil
    }

    func power(at now: Date) -> Int {
        if let fixedPower { return fixedPower }
        guard charging, let pressedWall else { return lastPower }
        return PlinkoGauge.power(held: now.timeIntervalSince(pressedWall))
    }

    /// 눌렀다. 시각은 이벤트 타임스탬프 (프레임이 아니라)
    func press(at time: Date) {
        guard !charging, !closed, blockReason(chips: store.chips, golden: store.golden()) == nil else { return }
        charging = true
        pressedAt = time
        pressedWall = .now
        message = nil
        onSound?(.chargeStart)
    }

    /// 뗐다. 누른 시각과 뗀 시각으로 파워를 정하고 던진다
    func release(at time: Date) {
        guard charging, let pressedAt else { return }
        // 두 이벤트 시각의 차이 (같은 시계). 어긋나 보이면(음수·지나치게 김) 화면 시계로 잰다
        var held = time.timeIntervalSince(pressedAt)
        if !(0...30).contains(held), let pressedWall { held = Date.now.timeIntervalSince(pressedWall) }
        let p = PlinkoGauge.power(held: held)
        charging = false
        self.pressedAt = nil
        pressedWall = nil
        onSound?(.chargeStop)
        submit(power: p)
    }

    /// 팝오버가 닫히는 등 뗌 없이 끝났을 때: 던지지 않고 취소
    func cancelCharge() {
        guard charging else { return }
        charging = false
        pressedAt = nil
        pressedWall = nil
        onSound?(.chargeStop)
    }

    private func submit(power p: Int) {
        let golden = useGolden && store.golden() > 0
        guard blockReason(chips: store.chips, golden: store.golden()) == nil else { return }
        let r = Request(amount: golden ? 100 : stake, lane: lane, power: p, golden: golden)
        lastPower = p
        queue.append(r)
        syncHold()
        onSound?(.launch)
        let grade = PlinkoGauge.grade(power: p)
        if grade != .none {
            gradeShown = grade
            gradeUntil = tick + 10
            if grade == .perfect { perfectUntil = tick + 10 }
            addPop(x: Self.x(2 * lane), y: 16, text: grade == .perfect ? "PERFECT" : "GOOD",
                   tone: grade == .perfect ? .gold : .cream)
            onSound?(grade == .perfect ? .perfect : .good)
        }
        if golden, store.golden() <= 1 { useGolden = false }
        Task { await pump() }
    }

    private func pump() async {
        guard !pumping else { return }
        pumping = true
        defer { pumping = false }
        while let r = queue.first, !closed {
            do {
                let d = try await store.net.plinkoDrop(amount: r.amount, lane: r.lane, power: r.power, golden: r.golden)
                queue.removeFirst()
                receive(d)
            } catch {
                queue.removeAll()
                auto = false
                message = error.localizedDescription
                syncHold()
            }
        }
        if closed { queue.removeAll() }
        syncHold()
    }

    /// 응답이 왔다: 지갑은 서버 값으로 바꾸되 화면에는 공이 닿을 때까지 지급액을 뺀 값을 보여준다
    func receive(_ d: PlinkoDrop) {
        store.update(d.player)
        guard !closed else { return }
        let id = nextID
        nextID += 1
        let rec = DropRec(id: id, response: d, unlanded: d.payout, reelPending: false,
                          feverPending: d.fever, feverLeft: d.feverBalls.count)
        drops.append(rec)
        spawn(PlinkoBallSpawn(ball: d.ball, drop: id, fever: false, grade: d.grade, lane: d.lane, level: d.level))
        syncHold()
    }

    // MARK: - 공 만들기

    private struct PlinkoBallSpawn {
        let ball: PlinkoBall
        let drop: Int
        let fever: Bool
        let grade: PlinkoDrop.Grade
        /// 옆 레인이면 가이드 핀을 앞에 둔다 (nil이면 분열 공: 분열 핀에서 시작)
        let lane: Int?
        var level = 0
        var originPin: PinPos?
        /// FEVER 공 비: 출발점을 첫 핀 위에서 이만큼 옮긴다
        var rain: (dx: Int, dy: Int)? = nil
        /// RETRY로 다시 떨어지는 공 (포켓을 지나가고, 떠 있는 공 수는 이미 세어 두었다)
        var retried = false
    }

    @discardableResult
    private func spawn(_ s: PlinkoBallSpawn, goldHits: Int = 0) -> Int {
        var stops: [PinPos] = []
        if s.ball.from == 1, let lane = s.lane {
            stops.append(PinPos(r: 0, j: 2 * lane))
        }
        for (i, j) in s.ball.js.enumerated() { stops.append(PinPos(r: s.ball.from + i, j: j)) }
        guard let first = stops.first else { return -1 }
        let originX: Int, originY: Int, fromTop: Bool
        if let origin = s.originPin {
            originX = Self.x(origin.j)
            originY = Self.y(origin.r) - 4
            fromTop = false
        } else {
            originX = Self.x(first.j) + (s.rain?.dx ?? 0)
            originY = s.rain?.dy ?? -4
            fromTop = true
        }
        let id = nextID
        nextID += 1
        var ball = SimBall(id: id, drop: s.drop, stops: stops, originX: originX, originY: originY, fromTop: fromTop,
                           source: s.ball, fever: s.fever, grade: s.grade, level: s.level)
        ball.goldHits = goldHits
        balls.append(ball)
        if !s.fever, !s.retried, let i = drops.firstIndex(where: { $0.id == s.drop }) { drops[i].liveBalls += 1 }
        return id
    }

    /// 지금 위치 (pt). 칸마다 3틱: 핀 위 → 옆으로 튕김 → 다음 핀 쪽
    func position(of b: SimBall) -> (x: Int, y: Int) {
        let a: (x: Int, y: Int) = b.seg == 0 ? (b.originX, b.originY) : hitPoint(b.stops[b.seg - 1])
        if b.sub == 0 { return a }
        let end: (x: Int, y: Int)
        if b.seg >= b.stops.count {
            end = (Self.x(2 * (b.source.bucket ?? 6) - 12), Self.bucketY + 6)
        } else {
            end = hitPoint(b.stops[b.seg])
        }
        let dx = Double(end.x - a.x), dy = Double(end.y - a.y)
        if b.sub == 1 {
            return (Int((Double(a.x) + dx * 0.35).rounded()), Int((Double(a.y) + (b.seg == 0 && b.fromTop ? dy * 0.4 : -2)).rounded()))
        }
        return (Int((Double(a.x) + dx * 0.75).rounded()), Int((Double(a.y) + dy * 0.55).rounded()))
    }

    private func hitPoint(_ pin: PinPos) -> (x: Int, y: Int) { (Self.x(pin.j), Self.y(pin.r) - 4) }

    // MARK: - 틱

    func enter() {
        closed = false
        sessionNet = 0
        if drops.isEmpty, fever == nil { letters = min(max(store.me?.plinkoLetters ?? 0, 0), Self.bonusLevel) }
        guard driver == nil else { return }
        // 정해진 시각마다 (sleep 길이만큼 기다리면 작업 시간만큼 틱이 조금씩 늘어진다). 많이 밀리면 몰아서 돌지 않고 다시 맞춘다
        driver = Task { [weak self] in
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                next += Self.tickInterval
                if next < clock.now - Self.tickInterval { next = clock.now + Self.tickInterval }
                try? await Task.sleep(until: next, tolerance: .milliseconds(2), clock: clock)
                guard let self else { return }
                self.driverTick()
            }
        }
    }

    /// 팝오버가 닫혔다: 연출을 그대로 멈춰 두고, 다시 열면(`enter`) 이어서 재생한다.
    /// 접어 버리면 포켓으로 가던 공의 FEVER를 못 보고 B·O·N·U·S만 바뀐 것처럼 보인다
    func pause() {
        cancelCharge()
        auto = false
        driver?.cancel()
        driver = nil
    }

    /// 화면을 떠난다. 서버에 이미 간 판의 지갑은 `store`가 갖고 있으니 연출만 접는다.
    /// 아직 못 보여 준 FEVER가 있으면 라운지 알림으로 알린다
    func leave() {
        if !closed {
            let unseen = drops.filter { $0.response.fever && $0.feverPending }
            if !unseen.isEmpty {
                let total = unseen.reduce(Int64(0)) { $0 + $1.response.payout }
                store.announce("429 429 429 · FEVER +\(Self.fmt(total))칩", golden: true)
            }
        }
        closed = true
        cancelCharge()
        driver?.cancel()
        driver = nil
        balls = []
        drops = []
        reel = nil
        fever = nil
        reelQueue = []
        retries = []
        bonusEnterAt = nil
        lettersOff = nil
        syncHold()
    }

    /// 개발용: 틱 간격 측정 (log가 있을 때만)
    @ObservationIgnored private var perfLast: Date?
    @ObservationIgnored private var perfGaps: [Double] = []

    private func perfMark() {
        guard let log else { return }
        let now = Date()
        if let last = perfLast { perfGaps.append(now.timeIntervalSince(last) * 1000) }
        perfLast = now
        if perfGaps.count >= 100 {
            let s = perfGaps.sorted()
            log(String(format: "perf 틱 간격 ms p50 %.1f p95 %.1f max %.1f", s[50], s[95], s[99]))
            perfGaps = []
        }
    }

    @ObservationIgnored private var perfWork: [Double] = []

    private func driverTick() {
        perfMark()
        let began = Date()
        defer {
            if log != nil {
                perfWork.append(Date().timeIntervalSince(began) * 1000)
                if perfWork.count >= 100 {
                    let s = perfWork.sorted()
                    log?(String(format: "perf 틱 작업 ms p50 %.2f p95 %.2f max %.2f", s[50], s[95], s[99]))
                    perfWork = []
                }
            }
        }
        if charging { onSound?(.chargeLevel(power(at: .now))) }
        if auto, !charging, Date().timeIntervalSince(lastAutoAt) >= 0.6 {
            lastAutoAt = .now
            if blockReason(chips: store.chips, golden: store.golden()) == nil {
                submit(power: Int.random(in: 0...1000, using: &rng))
            }
        }
        guard needsStep else { return }
        step()
    }

    private var needsStep: Bool {
        !balls.isEmpty || reel != nil || fever != nil || !pops.isEmpty || !coins.isEmpty || banner != nil || beam != nil
            || !pinFlash.isEmpty || !bucketFlash.isEmpty || shakeUntil >= tick || gradeUntil >= tick || perfectUntil >= tick
            || !reelQueue.isEmpty || !retries.isEmpty || lettersOff != nil || bonusEnterAt != nil
    }

    /// 스냅샷용: 틱을 n번 돌린다
    func advance(_ n: Int) { for _ in 0..<n { step() } }

    /// B·O·N·U·S가 다 켜진 BONUS 보드 (다음 포켓까지)
    var bonus: Bool { letters >= Self.bonusLevel && fever == nil }

    /// 화면에 켜 둘 글자 수 (BONUS가 끝나면 S→U→N→O→B로 6틱마다 하나씩 꺼진다)
    var litLetters: Int {
        guard let off = lettersOff else { return letters }
        return max(letters, off.from - max(0, tick - off.start) / 6)
    }

    /// BONUS 진입 연출 중이면 지금 번쩍이는 글자 (3틱마다 B→O→N→U→S, 두 바퀴)
    var bonusChase: Int? {
        guard let start = bonusEnterAt, tick - start < 30 else { return nil }
        return (tick - start) / 3 % Self.letterChars.count
    }

    /// 그릴 보드 레벨: 화면의 글자와, 아직 날고 있는 공(FEVER 공 포함)이 쓴 레벨 중 큰 것
    var boardLevel: Int {
        let flying = balls.lazy.filter { !$0.done }.map(\.level).max() ?? 0
        let pending = retries.lazy.map(\.spawn.level).max() ?? 0
        return max(letters, flying, pending)
    }

    /// 스냅샷용: 이미 모은 글자 수
    func previewLetters(_ n: Int) { letters = n }

    private func step() {
        tick += 1
        let t = tick
        pinSounds = 0
        var born: [SimBall] = []
        var order: [Int] = []
        for i in balls.indices where !balls[i].done {
            let p = position(of: balls[i])
            balls[i].trail.insert(p, at: 0)
            if balls[i].trail.count > 3 { balls[i].trail.removeLast(balls[i].trail.count - 3) }
            balls[i].sub += 1
            if balls[i].sub > 2 {
                balls[i].sub = 0
                balls[i].seg += 1
                if balls[i].seg > balls[i].stops.count {
                    order.append(i)
                } else {
                    hit(ball: i, stopIndex: balls[i].seg - 1, born: &born)
                }
            }
        }
        for i in order { land(ball: i) }
        balls.removeAll { $0.done }
        balls.append(contentsOf: born)

        stepRetries()
        stepReel()
        stepFever()
        finishDrops()
        if let off = lettersOff, litLetters <= letters, t > off.start { lettersOff = nil }
        if let start = bonusEnterAt, t - start >= 30 { bonusEnterAt = nil }

        pinFlash = pinFlash.filter { $0.value.until >= t }
        bucketFlash = bucketFlash.filter { $0.value.until >= t }
        pops.removeAll { t - $0.born >= 14 }
        coins.removeAll { t - $0.born >= 16 }
        for i in coins.indices {
            coins[i].x += coins[i].vx
            coins[i].y += coins[i].vy
            coins[i].vy += 0.9
        }
        if let b = banner, b.until < t { banner = nil }
        if let b = beam, b.until < t { beam = nil }
    }

    // MARK: 핀에 닿음

    private func hit(ball i: Int, stopIndex: Int, born: inout [SimBall]) {
        let b = balls[i]
        let pin = b.stops[stopIndex]
        let p = hitPoint(pin)
        if b.isPocket, stopIndex == b.stops.count - 1 {
            balls[i].done = true
            if let d = drops.firstIndex(where: { $0.id == b.drop }) {
                drops[d].liveBalls -= 1
                drops[d].reelPending = true
                // 포켓에 잡힌 것도 그 판의 결과: 건 칩을 여기서 뺀다 (777·BAR·FEVER는 나중에 더해진다)
                sessionNet -= chargeStake(d)
            }
            pinFlash[pin] = Flash(until: tick + 30, tone: .gold)
            addPop(x: p.x, y: p.y - 16, text: "POCKET!", tone: .gold)
            onSound?(.pocket)
            reelQueue.append(b.drop)
            startReelIfPossible()
            return
        }
        var tone: PlinkoTone = fever != nil || bonus ? .gold : .neon
        var plain = true
        if Self.bumpPins(level: b.level).contains(pin) {
            tone = .green
        } else if Self.funnelPins(level: b.level).contains(pin) {
            tone = .goldLight
        }
        if Self.goldPins(level: b.level).contains(pin) {
            balls[i].goldHits += 1
            tone = .goldLight
            plain = false
            addPop(x: p.x, y: p.y - 12, text: "+0.3", tone: .gold)
            onSound?(.gold(x: p.x))
        } else if Self.splitPins(level: b.level).contains(pin), !b.split, let clone = b.source.split == pin.r ? b.source.clone : nil {
            tone = .cyan
            plain = false
            balls[i].split = true
            addPop(x: p.x, y: p.y - 12, text: "SPLIT", tone: .cyan)
            onSound?(.split)
            let spawnBall = PlinkoBallSpawn(ball: clone, drop: b.drop, fever: b.fever, grade: b.grade, lane: nil,
                                            level: b.level, originPin: pin)
            spawnLater(spawnBall, born: &born, splitFrom: b)
        }
        if plain, pinSounds < 4 {
            pinSounds += 1
            onSound?(.pin(row: pin.r, x: p.x))
        }
        pinFlash[pin] = Flash(until: tick + 4, tone: tone)
    }

    /// 분열 공은 같은 틱에 태어나서 다음 틱부터 움직인다
    private func spawnLater(_ s: PlinkoBallSpawn, born: inout [SimBall], splitFrom parent: SimBall) {
        var stops: [PinPos] = []
        for (i, j) in s.ball.js.enumerated() { stops.append(PinPos(r: s.ball.from + i, j: j)) }
        // 마지막 줄(11)에서 분열한 공은 서버가 `from = 11, js = [j]`(갈라진 핀 한 점)로 보낸다.
        // 이미 그 핀 위에 있으니 그 점은 건너뛰고 바로 칸으로 간다
        guard let pin = s.originPin else { return }
        if stops.first == pin { stops.removeFirst() }
        var clone = SimBall(id: nextID, drop: s.drop, stops: stops, originX: Self.x(pin.j), originY: Self.y(pin.r) - 4,
                            fromTop: false, source: s.ball, fever: s.fever, grade: s.grade, level: parent.level)
        clone.goldHits = parent.goldHits
        clone.split = true
        nextID += 1
        born.append(clone)
        if !s.fever, let d = drops.firstIndex(where: { $0.id == s.drop }) { drops[d].liveBalls += 1 }
    }

    /// RETRY 칸에 떨어진 공: 칸 위에 `Retry-After`를 띄우고 잠깐 뒤 가운데 레인 위에서 같은 공을 다시 떨어뜨린다.
    /// 떠 있는 공 수는 그대로 두어(내리지 않고) 그 판이 끝나지 않게 한다
    private func queueRetry(_ b: SimBall, _ next: PlinkoBall) {
        let x = Self.x(2 * Self.retryBucket - 12)
        bucketFlash[Self.retryBucket] = BucketFlash(until: tick + 8, tier: .win)
        addPop(x: x, y: Self.bucketY - 12, text: "Retry-After", tone: .gold)
        onSound?(.retry)
        log?("retry 칸 \(Self.retryBucket) → 가운데 레인에서 다시\(b.fever ? " (FEVER)" : "")")
        retries.append((at: tick + 6,
                        spawn: PlinkoBallSpawn(ball: next, drop: b.drop, fever: b.fever, grade: .none, lane: 0,
                                               level: b.level, retried: true),
                        goldHits: b.goldHits))
    }

    private func stepRetries() {
        let due = retries.filter { $0.at <= tick }
        guard !due.isEmpty else { return }
        retries.removeAll { $0.at <= tick }
        for r in due { spawn(r.spawn, goldHits: r.goldHits) }
    }

    // MARK: 칸에 닿음

    private func land(ball i: Int) {
        let b = balls[i]
        balls[i].done = true
        let t = tick
        guard let bucket = b.source.bucket else { return }
        if let next = b.source.retry {
            queueRetry(b, next)
            return
        }
        let rec = drops.firstIndex(where: { $0.id == b.drop })
        let pay = b.source.payout
        let mult = b.source.mult
        let x = Self.x(2 * bucket - 12)
        // FEVER 공은 배수가 1.5배라 같은 칸이면 같은 등급이 되게 나눠서 본다
        let base = b.fever ? mult / Self.feverMult : mult
        let tier: Tier = base >= 16 ? .max : base >= 4 ? .big : base >= 1.1 ? .win : .lose
        // 순이익: 그 판의 첫 결과면 건 칩을 뺀다 (분열한 판은 먼저 닿은 공이, FEVER 공은 이미 낸 판이라 지급액 그대로)
        var gain = pay
        if !b.fever, let rec { gain -= chargeStake(rec) }
        sessionNet += gain
        if let rec {
            drops[rec].unlanded -= pay
            if !b.fever { drops[rec].liveBalls -= 1 }
        }
        log?("land 칸 \(bucket) ×\(Self.mt(mult)) 지급 \(pay)\(b.fever ? " (FEVER)" : "")\(b.source.gold > 0 ? " 골드 +\(Self.mt(b.source.gold))" : "") · 표시 칩 \(shown(chips: store.chips))")
        bucketFlash[bucket] = BucketFlash(until: t + 8, tier: tier)
        switch tier {
        case .max: onSound?(.max)
        case .big: onSound?(.big)
        case .win: onSound?(.win(mult: mult, x: x))
        case .lose: onSound?(.lose(x: x))
        }
        // FEVER 공 40개가 다 숫자를 띄우면 칸이 안 보인다: ×2 이상만
        if !b.fever || mult >= 2 {
            addPop(x: x, y: Self.bucketY - 12, text: Self.signed(gain),
                   tone: gain < 0 ? .neon : gain == 0 ? .dim : tier == .max ? .neon : tier == .big ? .gold : .green)
        }
        if b.fever {
            fever?.total += pay
        } else {
            streak = mult >= 1.1 ? streak + 1 : 0
        }
        if tier == .big || tier == .max {
            let isMax = tier == .max
            shake(isMax ? 14 : 8)
            burst(x: x, y: Self.bucketY, n: isMax ? 20 : 10)
            if fever == nil || isMax {
                banner = isMax
                    ? Banner(kind: .max, until: t + 36, big: "×" + Self.mt(mult), sub: "MAX DROP · +\(Self.fmt(gain))칩")
                    : Banner(kind: .big, until: t + 24, big: "×" + Self.mt(mult), sub: "BIG DROP · +\(Self.fmt(gain))칩")
            }
            if isMax { beam = Beam(x: x, until: t + 30) }
        }
    }

    // MARK: 스타트 포켓 릴

    private func startReelIfPossible() {
        guard reel == nil, fever == nil, let id = reelQueue.first,
              let rec = drops.first(where: { $0.id == id }), let pocket = rec.response.pocket else { return }
        reelQueue.removeFirst()
        let t = tick
        let reach = pocket.reach
        let r = rec.response
        reel = Reel(start: t, result: pocket.reels,
                    stops: [t + 8, t + 14, t + (reach ? 34 : 22)],
                    fever: pocket.fever, reach: reach, drop: id, doneAt: nil,
                    prize: pocket.fever ? .fever : pocket.prize, win: pocket.win,
                    bonusStart: r.letters >= Self.bonusLevel && r.level < Self.bonusLevel,
                    bonusEnd: r.level >= Self.bonusLevel)
        log?("reel \(pocket.reels.joined(separator: " ")) \(pocket.fever ? "FEVER" : pocket.prize.map { "\($0.rawValue) +\(pocket.win)" } ?? "꽝")\(reach ? " 리치" : "") · 글자 \(r.level) → \(r.letters)")
    }

    private func stepReel() {
        let t = tick
        if reel == nil { startReelIfPossible() }
        guard var r = reel else { return }
        if r.doneAt == nil {
            if r.stops.contains(t) { onSound?(.reelStop) } else if t % 2 == 0 { onSound?(.reelTick) }
            if r.reach, t >= r.stops[1], t < r.stops[2], (t - r.stops[1]) % 8 == 0 { onSound?(.reach) }
            if t >= r.stops[2] {
                r.doneAt = t
                reel = r
                finishReel(r)
                return
            }
        }
        if let done = r.doneAt, t > done + (r.fever ? 20 : 16) { reel = nil }
    }

    private func finishReel(_ r: Reel) {
        let t = tick
        guard let d = drops.firstIndex(where: { $0.id == r.drop }) else { return }
        drops[d].reelPending = false
        let response = drops[d].response
        let next = min(max(response.letters, 0), Self.bonusLevel)
        if r.fever {
            let n = response.feverBalls.count
            fever = FeverRun(n: n, next: t + 10, drop: r.drop, nextLetters: next)
            // 글자는 FEVER 줄로 옮겨 가 있다가 FEVER가 끝나면 한 칸 오른다 (BONUS였으면 하나씩 꺼지고 0부터).
            // 보드는 FEVER 동안 이 판의 레벨 그대로
            letterFlash = nil
            bonusEnterAt = nil
            banner = Banner(kind: .fever, until: t + 24, big: "429 429 429",
                            sub: "FEVER · 공 \(n)개 · ×1.5")
            shake(10)
            burst(x: Self.cx, y: Self.top + 6 * Self.vStep, n: 16)
            onSound?(.fever)
            return
        }
        let win = r.win
        if win > 0 {
            // 777·BAR 지급은 릴이 멈출 때 지갑에 보인다
            drops[d].unlanded -= win
            sessionNet += win
            let seven = r.prize == .seven
            addPop(x: Self.cx, y: Self.y(Self.pocketPin.r) - 24, text: "+" + Self.fmt(win), tone: seven ? .gold : .cream)
            if seven {
                burst(x: Self.cx, y: Self.y(Self.pocketPin.r), n: 14)
                shake(6)
            }
            onSound?(.prize(seven: seven))
            log?("prize \(r.prize?.rawValue ?? "?") +\(win) · 표시 칩 \(shown(chips: store.chips))")
        }
        let wasBonus = letters >= Self.bonusLevel
        setLetters(next, at: t, quiet: win > 0)
        if wasBonus, next < Self.bonusLevel, r.prize != nil {
            // 당첨 문구가 릴 제목을 차지하니 BONUS 끝은 글자 줄 아래에 따로 띄운다
            addPop(x: 45, y: 34, text: "BONUS 끝", tone: .muted)
        }
    }

    /// 글자 수를 바꾼다. 오르면 다음 글자가 반짝이며 켜지고 그 레벨의 새 핀이 생긴다.
    /// S가 켜지면 BONUS 진입, BONUS에서 내려가면 S→U→N→O→B로 꺼진다(`animateOff`)
    private func setLetters(_ next: Int, at t: Int, quiet: Bool = false, animateOff: Bool = true) {
        if next > letters {
            lettersOff = nil
            letterFlash = (next - 1, t + 20)
            for lv in (letters + 1)...next {
                for pin in Self.goldByLevel[lv] { pinFlash[pin] = Flash(until: t + 24, tone: .goldLight) }
                for pin in Self.splitByLevel[lv] { pinFlash[pin] = Flash(until: t + 24, tone: .cyan) }
                for pin in Self.bumpByLevel[lv] { pinFlash[pin] = Flash(until: t + 24, tone: .green) }
                for pin in Self.funnelByLevel[lv] { pinFlash[pin] = Flash(until: t + 30, tone: .goldLight) }
            }
            if next >= Self.bonusLevel {
                enterBonus(at: t)
            } else if !quiet {
                onSound?(.letter)
            }
        } else if next < letters {
            letterFlash = nil
            bonusEnterAt = nil
            if animateOff, letters >= Self.bonusLevel { lettersOff = (from: letters, start: t + 6) }
        }
        letters = next
    }

    /// BONUS 진입 (약 2초): 글자가 B→O→N→U→S 두 바퀴 번쩍, 보드 흔들림 + 금화, 가운데 `BONUS!` 배너,
    /// 깔때기 핀과 RETRY 칸이 반짝이며 생긴다
    private func enterBonus(at t: Int) {
        bonusEnterAt = t
        letterFlash = nil
        retrySparkleUntil = t + 30
        banner = Banner(kind: .bonus, until: t + 34, big: "BONUS!", sub: "다음 포켓까지")
        shake(10)
        burst(x: Self.cx, y: Self.top + 4 * Self.vStep, n: 16)
        onSound?(.bonus)
    }

    // MARK: FEVER

    private func stepFever() {
        let t = tick
        guard var f = fever else { return }
        if f.endAt == nil {
            if f.spawned < f.n, t >= f.next, let d = drops.first(where: { $0.id == f.drop }) {
                let ball = d.response.feverBalls[f.spawned]
                // 서버는 FEVER 공의 레인을 따로 알리지 않는다. 첫 줄이 1이면 첫 핀 j(±1)가 곧 레인
                let lane = ball.from == 1 ? (ball.js.first ?? 0) : 0
                // 공 비: 위쪽 여기저기서 쏟아져 입구 핀으로 모인다
                let rain = (dx: Int.random(in: -40...40, using: &rng), dy: -Int.random(in: 4...24, using: &rng))
                spawn(PlinkoBallSpawn(ball: ball, drop: f.drop, fever: true, grade: .none, lane: lane,
                                      level: d.response.level, rain: rain))
                f.spawned += 1
                f.next = t + 2
                if let i = drops.firstIndex(where: { $0.id == f.drop }) { drops[i].feverLeft -= 1 }
            }
            if f.spawned >= f.n, !balls.contains(where: { $0.fever }), !retries.contains(where: { $0.spawn.fever }) {
                f.endAt = t
                banner = Banner(kind: .feverEnd, until: t + 40, big: "+" + Self.fmt(f.total), sub: "FEVER 끝 · 공 \(f.n)개 합계")
                letterFlash = nil
                shake(12)
                burst(x: Self.cx, y: Self.bucketY, n: 24)
                onSound?(.max)
                if let i = drops.firstIndex(where: { $0.id == f.drop }) { drops[i].feverPending = false }
            }
        }
        if let end = f.endAt, t > end + 40 {
            fever = nil
            // BONUS였으면 FEVER 줄에서 이미 하나씩 꺼졌다
            setLetters(f.nextLetters, at: t, animateOff: false)
            startReelIfPossible()
        } else {
            fever = f
        }
    }

    /// 다 끝난 판을 치운다. 남은 지급액이 있으면(서버·연출 차이) 지갑에 그대로 보여준다
    private func finishDrops() {
        let before = drops.count
        drops.removeAll { $0.liveBalls <= 0 && !$0.reelPending && !$0.feverPending }
        if drops.count != before { syncHold() }
        if drops.isEmpty && queue.isEmpty { syncHold() }
    }

    private func syncHold() {
        store.holdDropEvents(!drops.isEmpty || !queue.isEmpty)
    }

    // MARK: 효과

    private func addPop(x: Int, y: Int, text: String, tone: PlinkoTone) {
        pops.append(Pop(id: nextID, x: x, y: y, text: text, tone: tone, born: tick))
        nextID += 1
    }

    private func burst(x: Int, y: Int, n: Int) {
        for _ in 0..<n {
            let vx = (Double.random(in: 0..<1, using: &rng) * 2 - 1) * 5
            let vy = -(3 + Double.random(in: 0..<1, using: &rng) * 5)
            coins.append(Coin(id: nextID, x: Double(x), y: Double(y), vx: vx, vy: vy, born: tick))
            nextID += 1
        }
    }

    private func shake(_ n: Int) {
        if !reduced { shakeUntil = max(shakeUntil, tick + n) }
    }

    /// 화면 흔들림 (pt). 4틱 주기
    var shakeOffset: (x: Int, y: Int) {
        guard tick <= shakeUntil else { return (0, 0) }
        return [(2, 0), (-2, 1), (1, -1), (-1, 0)][tick % 4]
    }

    /// 포켓이 열린 걸로 보여야 하나: VIP HOUR이거나 GOOD·PERFECT 공이 포켓 줄을 지나기 전
    var pocketOpen: Bool {
        vip || balls.contains { !$0.done && !$0.fever && $0.grade != .none && $0.row <= Self.pocketPin.r }
    }

    static func fmt(_ n: Int64) -> String { max(0, n).formatted(.number) }

    /// +15 / −20 / ±0 (빼기는 진짜 마이너스 기호)
    static func signed(_ n: Int64) -> String {
        n > 0 ? "+" + fmt(n) : n < 0 ? "−" + fmt(-n) : "±0"
    }

    /// 그 판의 건 칩을 이번 판 손익에서 한 번만 뺀다. 뺀 금액을 돌려준다 (황금 칩은 0)
    private func chargeStake(_ i: Int) -> Int64 {
        guard !drops[i].charged else { return 0 }
        drops[i].charged = true
        return drops[i].response.golden ? 0 : drops[i].response.amount
    }

    /// 소수 첫째 자리까지 (정수면 소수점 없이)
    static func mt(_ m: Double) -> String {
        let r = (m * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(r)
    }
}

/// 연출용 난수 (스냅샷에서 같은 그림이 나오게 시드를 줄 수 있다)
struct SplitMix: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
