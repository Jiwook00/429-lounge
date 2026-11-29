import AppKit
import Foundation
import LoungeCore
import LoungeNet
import Observation

/// 인디언 포커 (ADR-0023). 서버에 상주 프로세스가 없어 앉은 앱이 `ip_tick`을 불러 시간 초과·봇 행동·다음 판을 진행한다.
/// 그래서 이 객체는 화면이 아니라 `LoungeStore`가 들고 있고, 앉아 있는 동안은 팝오버를 닫아도 tick을 계속한다
/// (내 차례면 메뉴바 아이콘이 깜빡인다). 로비 목록은 포커 화면을 보고 있을 때만 읽는다.
@MainActor @Observable
final class IndianPokerTable {
    /// 칩 하나(약 10칩)가 자리 ↔ 판돈으로 날아가는 연출 (앱이 서버 상태 변화를 보고 만든다, 서버가 시각을 주지 않는다)
    struct ChipFlight: Equatable {
        enum Kind { case ante, bet, payout }
        let kind: Kind
        /// 자리 번호: 앤티·베팅은 낸 자리(→ 판돈), 지급은 받는 자리(판돈 →)
        let seat: Int
        /// 출발 시각 (로컬). `.distantPast`면 이미 놓여 있는 칩(처음 보는 판)
        let at: Date
        let chips: Int64

        var toPot: Bool { kind != .payout }
        var lands: Date { at.addingTimeInterval(IndianPokerTable.chipFlight) }
    }

    /// 자리마다 마지막 행동을 처음 본 때 (말풍선)
    struct SeenAction: Equatable {
        let action: IPSeat.Action
        /// 베팅·콜·올인이면 낸 칩, 레이즈면 올린 폭
        let amount: Int64
        let allIn: Bool
        let at: Date
    }

    /// 한 칩이 날아가는 시간 / 같은 행동의 칩 사이 간격 / 앤티 단계 봇 칩 간격
    nonisolated static let chipFlight: TimeInterval = 0.35
    static let chipGap: TimeInterval = 0.08
    static let botAnteGap: TimeInterval = 0.2
    /// 결과(`settledAt`) 뒤 내 카드 뒤집기 · 승자 표시 · 칩 쏟아짐 시작 (DESIGN.md §10 포커 칩·포커 카드)
    static let myFlipDelay: TimeInterval = 0.6
    static let winDelay: TimeInterval = 1.4
    static let payDelay: TimeInterval = 1.8

    /// 화면에 조용히 새 상태만 그리는 거절 (지난 차례, 딜 연출 중 등). 에러로 보이지 않는다
    static let quietRejections: Set<String> = ["stale_turn", "not_your_turn", "not_started", "stale_hand", "not_ante_phase", "already_anted"]

    weak var store: LoungeStore?
    /// 실행 중인 앱의 테이블 (앱 종료 때 일어나기). 스냅샷·도구는 nil
    static weak var current: IndianPokerTable?

    /// 열린 테이블 목록. 포커 화면(로비)을 볼 때와 팝오버를 열 때 읽는다
    private(set) var lobby: IPLobby?
    /// 앉아 있는 테이블
    private(set) var tableID: Int64?
    private(set) var state: IPState?
    private(set) var busy = false
    private(set) var message: String?
    /// 자리에서 빠진 이유 (로비 위 안내). 다시 앉으면 지운다
    private(set) var leftNotice: IPMe.LeftReason?
    /// 이번 판 칩 연출 (앤티·베팅·지급). 자리 칩 더미와 판돈 탑은 이걸 시각으로 거른다
    private(set) var flights: [ChipFlight] = []
    private(set) var actions: [Int: SeenAction] = [:]
    /// 가장 최근에 본 행동의 자리 (말풍선이 가장 밝다)
    private(set) var latestAction: Int?
    /// 내 앤티를 서버가 받은 시각 (소리)
    private(set) var anteAcceptedAt: Date?
    /// 서버 시각 − 로컬 시각 (가장 짧은 왕복 표본 기준이라 늦게 온 응답이 시계를 되감지 않는다)
    private var clock = ClockSkew()
    var skew: TimeInterval { clock.offset }
    /// 일어나는 중인 테이블. 서버가 이탈(`me.member == false`)을 돌려줄 때까지 다시 시도하고,
    /// 그동안은 자리 칸·버튼을 막고 로비·tick 응답이 이 자리를 되살리지 못하게 한다
    private(set) var leaving: Int64?
    /// 이탈을 몇 번 시도했는지 (실패하면 백오프: 1·2·4·8초)
    private(set) var leaveAttempts = 0
    /// 마지막으로 이탈을 끝낸 테이블과 그 시각. 그 전에 보낸 로비 응답의 `my_table`은 무시한다
    private var leftTable: (id: Int64, at: Date)?
    /// 입장 요청과 일어나기·종료가 겹칠 때 (입장이 커밋됐는데 응답이 늦는 동안 취소)
    private var gate = IPJoinGate()
    /// 입장 요청이 진행 중이거나, 입장 중에 취소해서 결과(이탈)를 기다리는 중
    var joinPending: Bool { gate.joining || gate.pending || gate.unresolved }
    /// 입장 중에 일어나기·종료를 눌러 결과를 기다리는 중 (라운지 타일 "나가는 중")
    var cancellingJoin: Bool { gate.pending }
    /// 입장 응답(실패)을 받은 시각. 그 전에 보낸 로비 조회는 입장 결과 판단에 쓰지 않는다
    private var joinFinishedAt: Date?
    /// 메뉴바 깜빡임 (내 차례나 내 앤티를 기다리는데 포커 화면을 안 보고 있을 때)
    private(set) var flash = false
    /// 새 테이블 최대 인원 (2~4, 기본 4). 빈 자리는 봇이 채우고 사람이 오면 다음 판부터 비킨다.
    /// 만드는 요청 중엔 바꿀 수 없다(`chooseSeats`) → 미리보기와 서버로 간 값이 늘 같다
    private(set) var maxSeats = 4
    /// 만들기 화면에서 고른 앤티 (프리셋 10·20·50·100). 칩이 모자라면 `create()` 전에 낮춘다
    private(set) var ante = Int(IndianPoker.ante)
    /// 로비에서 "새 테이블 만들기"를 눌러 만들기 화면을 보는 중
    var creating = false
    /// 레이즈(베팅) 패널을 펼쳤는지와 고른 금액 ("지금 베팅 위로 더 올리는 칩")
    var raising = false
    var raiseAmount: Int64 = 0
    /// 포커 화면을 보고 있는지 (RootView가 정한다). 팝오버가 열려 있는지는 store.viewing
    var watching = false {
        didSet {
            if watching { kick() }
            updateFlash()
        }
    }

    private var loopTask: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var changes: Task<Void, Never>?
    private var changesKey: Int64?
    private var flashTask: Task<Void, Never>?
    private var settledSeen: Int64?
    private var payoutPlanned: Int64?
    private var turnAnnounced: String?

    /// 화면 효과음 (뷰가 붙인다. 스냅샷·라이브 도구에선 없음)
    var onSound: ((GameAudio.Effect) -> Void)?

    init() {}

    var myID: UUID? { store?.me?.id }
    var hand: IPHand? { state?.hand }
    var seats: [IPSeat] { state?.seats ?? [] }
    var mySeat: IPSeat? { state?.mySeat }
    var seated: Bool { tableID != nil }

    func local(_ server: Date) -> Date { server.addingTimeInterval(-skew) }
    func server(_ local: Date) -> Date { local.addingTimeInterval(skew) }

    /// 지금 내 차례(버튼을 켤 때)인지. 딜 연출 4초와 마감 뒤, 일어나는 중엔 false
    func myTurn(at now: Date) -> Bool { leaving == nil && (state?.isMyTurn(at: server(now)) ?? false) }
    func options(at now: Date) -> IPOptions? { leaving == nil ? state?.myOptions(at: server(now)) : nil }
    /// 지금 앤티 팝업을 띄울 때 (앤티 단계, 앉아 있고, 아직 안 냈고, 마감 전)
    func needsAnte(at now: Date) -> Bool { leaving == nil && (state?.needsMyAnte(at: server(now)) ?? false) }

    /// 딜 연출이 시작되는 로컬 시각 (앤티가 끝나고 카드를 나눈 때)
    var dealStart: Date? {
        guard let h = hand, h.phase != .ante else { return nil }
        return (h.dealtAt ?? h.turnStartedAt?.addingTimeInterval(-IndianPoker.dealSeconds)).map(local)
    }

    /// 딜 연출 중 (카드 비행 → 상대 카드 뒤집기 → 보기). 첫 차례는 이 뒤에 시작한다
    func dealing(at now: Date) -> Bool {
        guard let h = hand, h.phase == .betting, let start = dealStart else { return false }
        return now < start.addingTimeInterval(IndianPoker.dealSeconds)
    }

    /// 앤티 단계 (마감 시각이 지났어도 서버가 정리해 줄 때까지)
    func anting() -> Bool { hand?.phase == .ante }

    /// 판 도중에 앉아서 이번 판엔 못 끼고 다음 판 앤티를 기다림 (앤티 단계에선 내 앤티를 기다리는 것이라 아님)
    var waitingNextHand: Bool {
        guard seated, let h = hand, state?.me.member == true else { return false }
        return h.phase != .ante && mySeat == nil
    }

    // MARK: - Lifecycle

    /// 앱을 켤 때: 앉아 있던 테이블이 있으면 다시 tick을 시작한다
    func resume() async {
        await refreshLobby()
    }

    /// 라운지 타일용 + 앉은 테이블 확인
    func refreshLobby() async {
        let sent = Date()
        guard let store, store.me != nil, let l = try? await store.net.ipLobby() else { return }
        applyLobby(l, sent: sent)
    }

    /// 로비 응답의 `my_table`로 앉은 테이블을 되찾는다 (앱을 다시 켰을 때). 일어나는 중이거나,
    /// 이탈을 끝내기 전에 보낸 요청의 응답이면 그 자리를 되살리지 않는다.
    /// 입장 중에 취소했으면 그 자리는 되찾지 않고 바로 이탈한다
    private func applyLobby(_ l: IPLobby, sent: Date) {
        lobby = l
        if let left = leftTable, left.id == l.myTable, sent <= left.at { return }
        guard tableID == nil || gate.pending, leaving == nil || gate.pending else { return }
        // 입장 결과를 모르는 동안엔 입장 응답(실패)을 받은 뒤에 보낸 조회만 믿는다 (그 전 조회는 커밋 전일 수 있음)
        if gate.unresolved, let finished = joinFinishedAt, sent < finished { return }
        follow(gate.lobby(myTable: l.myTable))
    }

    /// 입장 결과를 확인하는 조회. 실패하면 정해진 횟수 안에서 다시 (IPJoinGate.probeFailed)
    private func probeLobby() async {
        guard let store else { return }
        let sent = Date()
        do {
            applyLobby(try await store.net.ipLobby(), sent: sent)
        } catch {
            follow(gate.probeFailed())
        }
    }

    /// 최대 인원 고르기. 입장·만들기 요청 중엔 잠긴다
    func chooseSeats(_ seats: Int) {
        guard !busy, !joinPending else { return }
        maxSeats = IndianPoker.clampSeats(seats)
    }

    /// 앤티 고르기. 입장·만들기 요청 중엔 잠긴다
    func chooseAnte(_ ante: Int) {
        guard !busy, !joinPending, IndianPoker.antePresets.contains(ante) else { return }
        self.ante = ante
    }

    /// 만들기 화면을 열 때: 가진 칩으로 낼 수 있는 앤티까지 낮춘다 (고른 값 이하의 가장 큰 프리셋)
    func fitAnte(chips: Int64) {
        if let fit = IndianPoker.affordableAnte(chips: chips, preferred: ante) { ante = fit }
    }

    /// 입장 판단 결과를 따른다
    private func follow(_ step: IPJoinGate.Step) {
        // 응답 유실 뒤 좌석 조회로 복구한 경우도 성공 응답처럼 만들기 화면을 접는다
        if IPJoinGate.seats(step) { creating = false }
        switch step {
        case .none:
            break
        case .sit(let id):
            guard tableID == nil, leaving == nil else { return }
            tableID = id
            kick()
        case .leave(let id):
            // 커밋된 입장을 취소: 그 자리를 받아 바로 일어나기 (화면은 앉은 상태를 그리지 않는다)
            guard leaving != id else { return }
            tableID = id
            state = nil
            leaving = id
            leaveAttempts = 0
            kick()
        case .probe(let after):
            Task {
                if after > 0 { try? await Task.sleep(for: .seconds(after)) }
                await probeLobby()
            }
        }
    }

    /// 루프가 없으면 시작하고, 자고 있으면 깨운다
    private func kick() {
        if loopTask == nil {
            loopTask = Task { [weak self] in
                await self?.loop()
                self?.loopTask = nil
            }
        } else {
            nap?.cancel()
        }
    }

    private func loop() async {
        while !Task.isCancelled {
            guard let store else { return }
            var wake: TimeInterval = 5
            if let id = leaving {
                // 일어나기: 서버가 확인할 때까지 tick 대신 이탈만 다시 보낸다
                listen(table: nil)
                wake = await tryLeave(id)
                if leaving == nil { continue }
            } else if let id = tableID {
                listen(table: id)
                do {
                    let sent = Date()
                    apply(try await store.net.ipTick(table: id), sent: sent)
                    wake = nextWake()
                    if message == "연결이 끊겼어요" { message = nil }
                } catch {
                    message = "연결이 끊겼어요"
                    wake = 2
                }
            } else if watching {
                listen(table: 0)
                do {
                    let sent = Date()
                    applyLobby(try await store.net.ipLobby(), sent: sent)
                    if message == "연결이 끊겼어요" { message = nil }
                } catch {
                    message = "연결이 끊겼어요"
                }
                if tableID != nil { continue }
            } else {
                break
            }
            let t = Task { _ = try? await Task.sleep(for: .seconds(wake)) }
            nap = t
            await t.value
        }
        listen(table: nil)
    }

    /// Realtime "바뀌었다" 신호: 앉은 테이블(id) / 로비(0) / 끊기(nil). 받으면 바로 tick
    private func listen(table: Int64?) {
        guard changesKey != table else { return }
        changes?.cancel()
        changesKey = table
        guard let table, let store else { changes = nil; return }
        let stream = table == 0 ? store.net.ipLobbyChanges() : store.net.ipChanges(table: table)
        changes = Task { [weak self] in for await _ in stream { self?.nap?.cancel() } }
    }

    /// 1~2초마다(앤티·베팅 중이면 1초), 그리고 다음 마감(앤티 마감, 딜 끝, 차례 시작·마감, 다음 판) 조금 뒤에
    private func nextWake(now: Date = .now) -> TimeInterval {
        guard let h = hand else { return 2 }
        let base: TimeInterval = h.phase == .done ? 2 : 1
        let marks = [h.phase == .ante ? h.anteDeadline : nil, h.turnStartedAt, h.turnDeadline, h.phase == .done ? h.nextAt : nil]
            .compactMap { $0.map(local) }
            .filter { $0 > now }
        guard let next = marks.min() else { return base }
        return min(base, max(0.2, next.timeIntervalSince(now) + 0.15))
    }

    // MARK: - 상태 반영

    /// 서버 상태를 반영한다. `sent`는 요청을 보낸 시각(시계 보정용, 없으면 왕복 0으로 본다).
    /// 같은 테이블에서 지금 보이는 것보다 오래된 상태(이전 판·이전 차례·끝나기 전)는 버린다 → 결과·차례·판돈이 되감기지 않음
    @discardableResult
    func apply(_ s: IPState, sent: Date? = nil, at now: Date = .now) -> Bool {
        // 지금 앉은 테이블의 응답만 (일어난 뒤 늦게 온 행동 응답 등은 버린다)
        guard tableID == s.table.id else { return false }
        // 자리에서 빠졌거나 닫힌 테이블은 hand가 이전 판일 수 있어도(앤티를 아무도 안 냄) 늘 반영한다
        let removed = !s.me.member || s.table.status == .closed
        if !removed, let old = state, old.table.id == s.table.id, s.progress < old.progress { return false }
        // 일어나는 중이면 아직 앉아 있다는 응답으로 되살리지 않는다 (이탈 응답은 tryLeave가 처리)
        if leaving != nil, s.me.member { return false }
        clock.add(server: s.now, sent: sent ?? now, received: now)
        let old = state
        let fresh = s.hand?.id != old?.hand?.id
        state = s

        if !s.me.member || s.table.status == .closed {
            detach(reason: s.me.member ? nil : s.me.leftReason)
            return true
        }

        if fresh {
            flights = []
            actions = [:]
            latestAction = nil
            raising = false
        }
        if let h = s.hand {
            planChips(s, old: fresh ? nil : old, fresh: fresh, firstLook: old == nil, at: now)
            if !fresh, let prev = old { noticeActions(from: prev, to: s, at: now) }
            if fresh { seeActions(s, live: old != nil, at: now) }
            if h.phase == .done { planPayout(s, at: now) }
        }

        // 내 차례가 끝났으면 레이즈 패널을 접는다
        if raising, !(s.isMyTurn(at: s.now) || dealing(at: now)) { raising = false }
        if let h = s.hand, s.turn?.seat == s.mySeat?.seat, h.phase == .betting, turnAnnounced != "\(h.id):\(h.turnNo)",
           s.isMyTurn(at: s.now) {
            turnAnnounced = "\(h.id):\(h.turnNo)"
            onSound?(.yourTurn)
        }

        // 내 판이 정산되면 지갑 다시 읽기 (메뉴바 숫자)
        if let h = s.hand, h.phase == .done, settledSeen != h.id, let mine = s.mySeat {
            settledSeen = h.id
            if old?.hand?.id == h.id {
                // 사이드 팟만 받아 순수익이 마이너스여도 팟을 받았으면 이긴 소리
                if s.winners.contains(mine.seat) { onSound?(s.winners.count > 1 && (mine.net ?? 0) == 0 ? .push : .collect) }
            }
            Task { await store?.refreshMe() }
        }
        updateFlash()
        return true
    }

    // MARK: 칩 연출 계획

    private func append(_ kind: ChipFlight.Kind, seat: Int, chips: Int64, from start: Date) {
        guard chips > 0 else { return }
        // 칩 하나 = 약 10칩. 한 행동에 최대 6개를 0.08초 간격으로
        let n = Int(min(6, max(1, (chips + 9) / 10)))
        var left = chips
        for k in 0..<n {
            let part = k == n - 1 ? left : chips / Int64(n)
            left -= part
            flights.append(ChipFlight(kind: kind, seat: seat, at: start == .distantPast ? .distantPast : start.addingTimeInterval(Double(k) * Self.chipGap),
                                      chips: part))
        }
    }

    /// 서버가 알려 준 낸 칩(`put`)과 지금까지 계획한 칩의 차이를 연출로 만든다.
    /// 처음 보는 판이 이미 한참 진행 중이면(앱을 켰을 때) 연출 없이 놓여 있는 칩으로
    private func planChips(_ s: IPState, old: IPState?, fresh: Bool, firstLook: Bool, at now: Date) {
        guard let h = s.hand else { return }
        let live = !(fresh && firstLook) || now.timeIntervalSince(local(h.startedAt)) < 1.5
        var known: [Int: Int64] = [:]
        for f in flights where f.kind != .payout { known[f.seat, default: 0] += f.chips }
        // 앤티 단계가 열렸을 때 봇 칩은 0.2초 간격으로 (처음 본 시각이 늦으면 그때부터)
        let base = max(local(h.startedAt), now)
        var bots = 0
        for seat in s.seats.sorted(by: { $0.seat < $1.seat }) {
            let have = known[seat.seat] ?? 0
            let delta = seat.put - have
            let botSlot = seat.bot ? bots : 0
            if seat.bot { bots += 1 }
            guard delta > 0 else { continue }
            guard live else { flights.append(ChipFlight(kind: .bet, seat: seat.seat, at: .distantPast, chips: delta)); continue }
            var rest = delta
            if have == 0 {
                let ante = min(rest, s.table.ante)
                let at = seat.bot ? base.addingTimeInterval(Double(botSlot + 1) * Self.botAnteGap) : now
                append(.ante, seat: seat.seat, chips: ante, from: at)
                rest -= ante
            }
            append(.bet, seat: seat.seat, chips: rest, from: now)
        }
    }

    /// 결과: 내 카드가 뒤집히고 승자가 정해진 뒤 판돈 칩이 받는 자리로 쏟아진다 (팟마다 차례로)
    private func planPayout(_ s: IPState, at now: Date) {
        guard let h = s.hand, payoutPlanned != h.id else { return }
        payoutPlanned = h.id
        var start = (h.settledAt.map(local) ?? now).addingTimeInterval(Self.payDelay)
        for award in s.awards {
            for seat in award.seats {
                let chips = award.amount / Int64(max(1, award.seats.count))
                let before = flights.count
                append(.payout, seat: seat, chips: chips, from: start)
                start = start.addingTimeInterval(Double(flights.count - before) * Self.chipGap)
            }
        }
    }

    /// 판돈 칩 수 (지금까지 도착한 칩 − 이미 쏟아진 칩)
    func potChips(at now: Date, instant: Bool = false) -> Int64 {
        flights.reduce(0) { sum, f in
            if f.toPot { return (instant ? f.at : f.lands) <= now ? sum + f.chips : sum }
            return f.at <= now ? sum - f.chips : sum
        }
    }

    /// 한 자리가 이번 판에 낸 칩 (출발한 칩부터)
    func putChips(seat: Int, at now: Date) -> Int64 {
        flights.reduce(0) { $0 + ($1.toPot && $1.seat == seat && $1.at <= now ? $1.chips : 0) }
    }

    /// 한 자리가 판돈에서 받은 칩 (도착한 칩부터)
    func receivedChips(seat: Int, at now: Date) -> Int64 {
        flights.reduce(0) { $0 + (!$1.toPot && $1.seat == seat && $1.lands <= now ? $1.chips : 0) }
    }

    /// 처음 보는 행동을 말풍선 목록에 (판 시작 때 이미 있는 행동은 오래된 것으로)
    private func seeActions(_ s: IPState, live: Bool, at now: Date) {
        for seat in s.seats {
            guard let a = seat.lastAction else { continue }
            actions[seat.seat] = SeenAction(action: a, amount: seat.lastAmount ?? 0, allIn: seat.allIn, at: live ? now : .distantPast)
        }
    }

    /// 지난 상태와 비교해 새로 행동한 자리를 말풍선으로. 한 번에 여럿이면 지금 차례 바로 앞 자리가 가장 최근이다
    private func noticeActions(from prev: IPState, to s: IPState, at now: Date) {
        let before = Dictionary(uniqueKeysWithValues: prev.seats.map { ($0.seat, $0) })
        let changed = s.seats.filter { seat in
            guard seat.lastAction != nil, let b = before[seat.seat] else { return false }
            return b.lastAction != seat.lastAction || b.bet != seat.bet || b.folded != seat.folded || b.allIn != seat.allIn
        }
        guard !changed.isEmpty else { return }
        let cap = max(1, s.table.capacity)
        var pick = changed[changed.count - 1]
        if let turn = s.hand?.turnSeat {
            // 지금 차례 바로 앞 자리가 가장 최근에 행동했다 (지금 차례 자리는 한 바퀴 전)
            func recency(_ seat: Int) -> Int {
                let d = (turn - seat + cap) % cap
                return d == 0 ? cap : d
            }
            pick = changed.min { recency($0.seat) < recency($1.seat) } ?? pick
        }
        let raiseBy = max(0, (s.hand?.currentBet ?? 0) - (prev.hand?.currentBet ?? 0))
        for seat in changed {
            guard let action = seat.lastAction else { continue }
            let amount = action == .raise && raiseBy > 0 ? raiseBy : (seat.lastAmount ?? 0)
            actions[seat.seat] = SeenAction(action: action, amount: amount, allIn: seat.allIn, at: now)
        }
        latestAction = pick.seat
        guard let action = pick.lastAction else { return }
        let mine = pick.seat == s.mySeat?.seat
        switch action {
        case .bet, .raise, .call: onSound?(mine ? .betChip : .chips)
        case .check: onSound?(.stand)
        default: break
        }
    }

    private func detach(reason: IPMe.LeftReason?) {
        if let id = tableID { leftTable = (id, Date()) }
        tableID = nil
        leaving = nil
        if reason == .away || reason == .broke || reason == .noAnte { leftNotice = reason }
        raising = false
        flights = []
        actions = [:]
        listen(table: nil)
        Task { await store?.refreshMe() }
        updateFlash()
        if watching { kick() }
    }

    // MARK: - 행동

    func create() async {
        // 서버는 봇 수를 받는다: 최대 인원 − 나 (범위를 먼저 자른 뒤 뺀다)
        let bots = IndianPoker.bots(forSeats: maxSeats)
        let ante = ante
        await enter { try await $0.ipCreate(bots: bots, ante: ante) }
    }

    func join(_ table: Int64) async {
        await enter { try await $0.ipJoin(table: table) }
    }

    private func enter(_ call: @escaping @MainActor (LoungeClient) async throws -> IPState) async {
        guard let store, !busy, leaving == nil, tableID == nil, !joinPending else { return }
        busy = true
        defer { busy = false }
        gate.start()
        do {
            let s = try await call(store.net)
            let step = gate.finish(table: s.me.member ? s.table.id : nil, certain: true)
            if case .sit = step {
                leftNotice = nil
                message = nil
                creating = false
                tableID = s.table.id
                state = nil
                leftTable = nil
                apply(s)
                kick()
            } else {
                // 응답을 기다리는 동안 일어나기·종료를 눌렀다 → 앉은 화면 없이 바로 이탈
                follow(step)
            }
        } catch {
            // 서버가 확실히 거절한 코드만 "자리 없음". 그 밖(JSON 본문이 있는 5xx 포함)은 결과를 모르니 좌석 조회
            joinFinishedAt = Date()
            let step = gate.finish(table: nil, certain: IPJoinGate.isRejection(error))
            if !gate.pending { message = error.localizedDescription }
            if case .probe(after: 0) = step { await probeLobby() } else { follow(step) }
        }
        await store.refreshMe()
    }

    /// 일어나기 시작. 진행 중인 판이면 폴드 (낸 칩은 판돈에 남음).
    /// 서버가 이탈을 확인해야 끝난다: 실패하면 루프가 백오프로 다시 보내고, 그동안 화면은 "나가는 중"
    func leave() {
        // 입장 응답을 기다리는 중이면: 응답(또는 좌석 조회)을 받은 뒤 그 자리를 이탈한다
        if tableID == nil {
            if gate.cancel() { updateFlash() }
            return
        }
        guard let id = tableID, leaving == nil else { return }
        leaving = id
        leaveAttempts = 0
        raising = false
        updateFlash()
        kick()
    }

    /// 일어나고 서버가 확인할 때까지 기다린다 (앱 종료·개발 도구). 시간 안에 못 끝내면 false.
    /// 입장 응답을 기다리는 중이면 그 응답을 기다리고, 2초가 지나도 안 오면 ip_lobby로 서버 좌석을 한 번 조회한다
    @discardableResult
    func leaveAndWait(timeout: TimeInterval) async -> Bool {
        let start = Date()
        leave()
        let end = start.addingTimeInterval(timeout)
        var probed = false
        while leaving != nil || gate.pending, Date() < end {
            if gate.joining, !probed, Date().timeIntervalSince(start) > 2 {
                probed = true
                Task { await probeLobby() }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return leaving == nil && !gate.pending
    }

    /// 이탈 한 번 시도. 성공하면 자리를 비우고 0, 실패하면 다음 시도까지 기다릴 초
    private func tryLeave(_ id: Int64) async -> TimeInterval {
        guard let store else { return 2 }
        leaveAttempts += 1
        do {
            let s = try await store.net.ipLeave(table: id)
            if !s.me.member || s.table.status == .closed {
                leaving = nil
                tableID = nil
                state = nil
                leftTable = (id, Date())
                message = nil
                Task {
                    await store.refreshMe()
                    await refreshLobby()
                }
                updateFlash()
                return 0
            }
        } catch {
            if case LoungeError.server("no_table") = error {
                leaving = nil
                tableID = nil
                state = nil
                return 0
            }
        }
        message = "나가는 중 · 연결이 돌아오면 바로 일어나요"
        return min(8, pow(2, Double(leaveAttempts - 1)))
    }

    /// 이번 판 앤티(테이블 앤티, ADR-0024·0025). 서버는 안 되면 던지지 않고 최신 상태 + `rejected`를 준다.
    /// 지난 판·이미 냄·앤티 단계가 아님은 조용히 새 상태만, 잔액 부족은 문구로
    func ante() async {
        guard let store, let id = tableID, let h = hand, h.phase == .ante, !busy, leaving == nil else { return }
        busy = true
        defer { busy = false }
        do {
            let sent = Date()
            let s = try await store.net.ipAnte(table: id, hand: h.id)
            apply(s, sent: sent)
            if s.rejected == "not_member" {
                // 앉아 있지 않다 = 자리에서 빠짐: 로비로 (apply가 못 걷어 냈으면 여기서)
                if tableID == s.table.id { detach(reason: s.me.leftReason) }
                message = nil
            } else if let code = s.rejected, !Self.quietRejections.contains(code) {
                message = s.rejectedError?.localizedDescription
            } else {
                message = nil
                if s.rejected == nil {
                    anteAcceptedAt = .now
                    onSound?(.betChip)
                }
            }
        } catch {
            message = error.localizedDescription
        }
        await store.refreshMe()
    }

    /// 내 차례 행동. 판 ID·차례 번호를 같이 보내 지난 차례로 늦게 도착하면 서버가 거절한다 (그땐 새 상태만 조용히)
    func act(_ action: IPSeat.Action, amount: Int64? = nil) async {
        guard let store, let id = tableID, let h = hand, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let sent = Date()
            let s = try await store.net.ipAction(table: id, hand: h.id, turn: h.turnNo, action, amount: amount)
            apply(s, sent: sent)
            if let code = s.rejected, !Self.quietRejections.contains(code) {
                message = s.rejectedError?.localizedDescription
            } else {
                message = nil
                raising = false
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// 레이즈(베팅) 패널 열기: 최소 폭으로 시작
    func openRaise(at now: Date) {
        guard let o = options(at: now), o.canRaise else { return }
        raiseAmount = o.raiseIsAllInOnly ? o.allInAmount : o.minRaise
        raising = true
    }

    /// 패널 금액을 허용 범위로 (최소 폭 ~ 올인). 최소 폭만큼 없으면 올인만
    func clampRaise(_ amount: Int64, _ o: IPOptions) -> Int64 {
        if o.raiseIsAllInOnly { return o.allInAmount }
        return min(max(amount, o.minRaise), o.allInAmount)
    }

    func confirmRaise(at now: Date) async {
        guard let o = options(at: now) else { raising = false; return }
        await act(o.opened ? .raise : .bet, amount: clampRaise(raiseAmount, o))
    }

    // MARK: - 메뉴바 깜빡임

    /// 내 차례거나 내 앤티를 기다리는데 팝오버가 닫혀 있으면 0.3초마다 깜빡인다 (동작 줄이기면 켠 채로).
    /// 차례·앤티가 끝나거나 팝오버를 열면 멈춘다 (앤티를 놓치면 자리에서 일어나므로 차례와 같게 알린다)
    func updateFlash() {
        let should = seated && !(store?.viewing ?? false) && (myTurn(at: .now) || needsAnte(at: .now))
        guard should != (flashTask != nil) else { return }
        flashTask?.cancel()
        flashTask = nil
        flash = false
        guard should else { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        flashTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.myTurn(at: .now) || self.needsAnte(at: .now), !(self.store?.viewing ?? false) {
                self.flash = still || !self.flash
                try? await Task.sleep(for: .seconds(0.3))
            }
            self?.flash = false
            self?.flashTask = nil
        }
    }

    // MARK: - Preview

    /// 스냅샷: 서버 없이 상태를 넣는다. 칩 연출·말풍선은 시각이 정해진 것을 그대로 받는다 (`apply`가 만드는 것과 같은 모양)
    func preview(lobby: IPLobby? = nil, state: IPState? = nil, flights: [ChipFlight] = [], actions: [Int: SeenAction] = [:],
                 latestAction: Int? = nil, message: String? = nil, leftNotice: IPMe.LeftReason? = nil, raising: Int64? = nil,
                 leaving attempts: Int? = nil) {
        if let attempts, let state {
            leaving = state.table.id
            leaveAttempts = attempts
        }
        if let lobby { self.lobby = lobby }
        if let state {
            tableID = state.me.member ? state.table.id : nil
            self.state = state
        }
        self.flights = flights
        self.actions = actions
        self.latestAction = latestAction
        self.message = message
        self.leftNotice = leftNotice
        if let raising {
            raiseAmount = raising
            self.raising = true
        }
    }
}
