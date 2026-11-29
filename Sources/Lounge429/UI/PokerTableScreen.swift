import LoungeCore
import LoungeNet
import SwiftUI

/// 인디언 포커 테이블 화면 (ADR-0023 · ADR-0024, DESIGN.md §9). 블랙잭과 같은 만화 5컷 틀:
/// 위 1컷 딜러(판돈 탑 + 단계 표시) + 아래 2×2 자리 컷. 나는 늘 왼쪽 아래.
/// 시간으로 그린다: 서버 시각(`dealtAt` · `turnStartedAt` · `settledAt` …)과 앱이 정한 칩 연출 시각만으로 한 프레임이 정해진다.
/// 내 카드는 판이 끝날 때까지 서버가 안 보내서 늘 뒷면이다.
struct PokerTableScreen: View {
    @Bindable var table: IndianPokerTable
    let chips: Int
    var onBack: () -> Void = {}
    /// 스냅샷용: 규칙 카드를 펼친 상태로
    var showHelp = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.snapshotting) private var snapshotting
    @State private var help = false
    @State private var raiseText = ""
    @FocusState private var raiseFocused: Bool

    // MARK: - 배치

    /// 카드는 펠트(×2)와 달리 ×3 (39×51)
    private static let cardScale: CGFloat = 3
    /// 딜러 컷 안 덱 / 판돈 탑 (컷 안쪽 좌표, ×2 격자 기준)
    private static let deckOrigin = CGPoint(x: 134 * 2, y: 26 * 2)
    private static let potCenterX: CGFloat = 154
    private static let potBottom: CGFloat = 86
    /// 한 판의 시간표 (딜 4초: 비행 0.3초 간격 → 1.6초부터 상대 카드를 0.4초 간격으로 뒤집기 → 2.9초부터 보기)
    private static let dealGap: TimeInterval = 0.3
    private static let flipStart: TimeInterval = 1.6
    private static let flipGap: TimeInterval = 0.4
    private static let lookAt: TimeInterval = 2.9
    private static let frame: TimeInterval = 1.0 / 12

    // MARK: - 몸통

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let now = context.date
            VStack(spacing: 10) {
                topBar
                tableArea(now)
                bottomArea(now).frame(height: 76, alignment: .top)
                walletBar(now)
            }
            .onChange(of: soundCue(now)) { _, cue in
                if let cue { GameAudio.shared.play(cue.effect, at: cue.time, volume: cue.volume) }
            }
            .padding(14)
            .frame(width: LoungeView.width)
            .background(Theme.bg)
            .overlay { winOverlay(now) }
            .overlay(alignment: .top) {
                if help || showHelp {
                    PokerHelp { help = false }
                        .padding(.top, 44)
                        .padding(.horizontal, 14)
                }
            }
        }
        .foregroundStyle(Theme.cream)
    }

    // MARK: - 판 흐름

    private var state: IPState? { table.state }
    private var hand: IPHand? { table.hand }
    private var seats: [IPSeat] { table.seats }
    private var mine: IPSeat? { table.mySeat }
    private var capacity: Int { max(2, state?.table.capacity ?? 4) }
    /// 이 테이블의 앤티. 칩 탑 한 개 = 앤티 (앤티 10이면 지금처럼 10칩, 100이면 100칩)
    private var ante: Int64 { max(1, state?.table.ante ?? IndianPoker.ante) }
    private func units(_ chips: Int64, cap: Int) -> Int { Int(min(Int64(cap), (chips + ante - 1) / ante)) }
    private func isMe(_ seat: IPSeat) -> Bool { seat.playerId != nil && seat.playerId == table.myID }

    private enum Stage: Int { case ante, deal, bet, reveal }

    private func stage(_ now: Date) -> Stage {
        guard let h = hand else { return .ante }
        switch h.phase {
        case .ante: return .ante
        case .betting: return table.dealing(at: now) ? .deal : .bet
        case .done: return .reveal
        }
    }

    private var settled: Date? { hand?.settledAt.map(table.local) }
    private var done: Bool { hand?.phase == .done }

    /// 결과 연출 진행: 공개 → 내 카드 뒤집기 → 승자 → 칩 쏟아짐
    private func revealElapsed(_ now: Date) -> TimeInterval? {
        guard done, let settled else { return nil }
        return now.timeIntervalSince(settled)
    }

    /// 승자·금액을 보여도 되는 때
    private func resultsShown(_ now: Date) -> Bool { (revealElapsed(now) ?? -1) >= IndianPokerTable.winDelay }

    /// 카드 뒤집기 프레임: 0 뒷면 … 4 앞면
    private func flipStage(_ t: TimeInterval) -> Int {
        if t < 0 { return 0 }
        if reduceMotion { return 4 }
        return min(4, 1 + Int(t / Self.frame))
    }

    /// 내 카드 뒤집기: 가운데 골드 세로선 프레임에서 0.3초 머문다
    private func myFlipStage(_ now: Date) -> Int {
        guard let e = revealElapsed(now) else { return 0 }
        let t = e - IndianPokerTable.myFlipDelay
        if t < 0 { return 0 }
        if reduceMotion { return 4 }
        let f = Self.frame
        return t < f ? 1 : t < 2 * f + 0.3 ? 2 : t < 3 * f + 0.3 ? 3 : 4
    }

    // MARK: 딜 시간표

    /// 이번 판에 카드를 받는 자리 (번호 순)
    private var dealtSeats: [IPSeat] { seats.sorted { $0.seat < $1.seat } }

    private func dealAt(_ seat: IPSeat) -> Date? {
        guard let start = table.dealStart, let i = dealtSeats.firstIndex(where: { $0.seat == seat.seat }) else { return nil }
        return start.addingTimeInterval(Double(i) * Self.dealGap)
    }

    private func cardLanded(_ seat: IPSeat, _ now: Date) -> Bool {
        guard let at = dealAt(seat) else { return false }
        return now >= at.addingTimeInterval(reduceMotion ? 0 : IndianPokerTable.chipFlight)
    }

    /// 상대 카드 뒤집기 시작 시각 (자리 번호 순서로 0.4초 간격)
    private func flipAt(_ seat: IPSeat) -> Date? {
        guard let start = table.dealStart else { return nil }
        let opponents = dealtSeats.filter { !isMe($0) }
        guard let i = opponents.firstIndex(where: { $0.seat == seat.seat }) else { return nil }
        return start.addingTimeInterval(Self.flipStart + Double(i) * Self.flipGap)
    }

    /// 지금 이 자리 카드가 그려질 모양 (nil = 카드 없음)
    private func cardGrid(_ seat: IPSeat, _ now: Date) -> PixelGrid? {
        guard hand?.phase != .ante, cardLanded(seat, now) else { return nil }
        let suit = hand?.suit ?? .h
        if isMe(seat) {
            guard let rank = seat.card else { return BlackjackArt.card(-1) }
            return BlackjackArt.pokerFlip(rank, suit: suit, stage: myFlipStage(now))
        }
        guard let rank = seat.card, let at = flipAt(seat) else { return BlackjackArt.card(-1) }
        return BlackjackArt.pokerFlip(rank, suit: suit, stage: flipStage(now.timeIntervalSince(at)))
    }

    // MARK: 차례

    private func turnSeat(_ now: Date) -> Int? {
        guard hand?.phase == .betting, !table.dealing(at: now) else { return nil }
        return hand?.turnSeat
    }

    private func myTurn(_ now: Date) -> Bool { table.myTurn(at: now) }

    private func active(_ seat: IPSeat?, _ now: Date) -> Bool {
        guard let seat, !seat.folded else { return false }
        return turnSeat(now) == seat.seat
    }

    /// 내 차례 깜빡임: 0.33초마다 강약 (동작 줄이기면 늘 강하게)
    private func pulseStrong(_ now: Date) -> Bool {
        reduceMotion || Int(now.timeIntervalSinceReferenceDate * 3) % 2 == 0
    }

    // MARK: 칸 배정

    /// 자리 번호 → 화면 칸. 나는 늘 왼쪽 아래(2), 나머지는 U자 순서(왼쪽 위 3 → 오른쪽 위 0 → 오른쪽 아래 1)로 돌려 앉힌다
    private func slot(of seat: Int) -> Int {
        let anchor = state?.me.seat ?? mine?.seat ?? 1
        let d = ((seat - anchor) % capacity + capacity) % capacity
        return [2, 3, 0, 1][min(d, 3)]
    }

    private func seatNumber(slot: Int) -> Int? {
        (1...capacity).first { self.slot(of: $0) == slot }
    }

    private enum Cut {
        case player(IPSeat)
        /// 앤티 단계에서 아직 안 낸 회원
        case pending(IPMember)
        /// 판 도중에 앉아 다음 판을 기다리는 회원
        case waiting(IPMember)
        case vacant
        case closed
    }

    private func cut(slot: Int) -> Cut {
        guard let n = seatNumber(slot: slot) else { return .closed }
        let member = state?.members.first { $0.seat == n }
        let handSeat = seats.first { $0.seat == n }
        if let member, handSeat == nil || handSeat?.playerId != member.playerId {
            return hand?.phase == .ante ? .pending(member) : .waiting(member)
        }
        if let handSeat { return .player(handSeat) }
        return .vacant
    }

    // MARK: - 위 줄 / 지갑 줄

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Text("‹ 라운지").font(Fonts.small()).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            .help("자리에서 일어나 라운지로 (이번 판은 폴드)")
            GameSoundButton()
            Spacer()
            Text("인디언 포커").font(Fonts.bold()).foregroundStyle(Theme.neon).glow(Theme.neon)
            Spacer()
            Text("앤티 \(ante.formatted(.number))").font(Fonts.small()).foregroundStyle(Theme.gold)
                .accessibilityLabel("앤티 \(ante)칩")
            HStack(spacing: 4) {
                Rectangle().fill(Theme.green).frame(width: 6, height: 6)
                Text("TABLE · \(state?.members.count ?? 1)/\(capacity)").font(Fonts.small())
            }
            .foregroundStyle(Theme.green)
        }
    }

    /// 지갑 칩. 결과 때 서버 잔액은 이미 지급이 반영돼 있어서, 칩이 내 컷에 닿을 때까지 아직 못 받은 만큼을 뺀다
    private func wallet(_ now: Date) -> Int64 {
        guard let me = mine, let chips = me.chips else { return Int64(self.chips) }
        guard done, let payout = me.payout else { return chips }
        return chips - max(0, payout - table.receivedChips(seat: me.seat, at: now))
    }

    private func walletBar(_ now: Date) -> some View {
        HStack(spacing: 6) {
            PixelView(sprite: Sprites.chip, scale: 1)
            Text(wallet(now).formatted(.number)).font(Fonts.mono()).foregroundStyle(Theme.gold)
            Spacer()
            if let m = table.message {
                Text(m).font(Fonts.small()).foregroundStyle(Theme.neon).lineLimit(1)
            }
            Button { help.toggle() } label: {
                Text("?").font(Fonts.bold()).foregroundStyle(help ? Theme.bg : Theme.gold)
                    .frame(width: 20, height: 20)
                    .pixelBox(fill: help ? Theme.gold : Theme.goldBg, border: Theme.gold)
            }
            .buttonStyle(.plain)
            .help("인디언 포커 방법")
        }
    }

    // MARK: - 테이블

    private func tableArea(_ now: Date) -> some View {
        let myCutTurn = myTurn(now)
        return ZStack(alignment: .topLeading) {
            let focus = done && revealElapsed(now).map { $0 >= 0 && $0 < IndianPokerTable.winDelay } == true
            cutPanel(border: focus ? Theme.neon : Theme.gold, glow: focus ? Theme.neon : nil, rect: CutTable.dealerRect) {
                dealerContent(now, focus: focus)
            }
            ForEach(0..<4, id: \.self) { slot in
                let c = cut(slot: slot)
                let isMine = slot == 2
                let turn = { if case .player(let s) = c { return active(s, now) }; return false }()
                let border: Color = isMine && myCutTurn ? Theme.gold : turn ? Theme.neon : winBorder(c, now) ? Theme.gold : Theme.line
                let glowColor: Color? = isMine && myCutTurn ? Theme.gold : turn ? Theme.neon : winBorder(c, now) ? Theme.gold : nil
                cutPanel(border: border, glow: glowColor, rect: CutTable.slotRects[slot],
                         strong: isMine && myCutTurn && pulseStrong(now)) {
                    seatContent(c, slot: slot, myTurn: isMine && myCutTurn, now: now)
                }
            }
            flyingLayer(now)
            if table.needsAnte(at: now) { antePopup(now) }
            if table.raising, let o = table.options(at: now) { raisePopup(o) }
        }
        .frame(width: CutTable.size.width, height: CutTable.size.height, alignment: .topLeading)
    }

    private func cutPanel<C: View>(border: Color, glow: Color?, rect: CGRect, strong: Bool = false,
                                   @ViewBuilder content: () -> C) -> some View {
        content().cutPanel(border: border, glow: glow, rect: rect, strong: strong)
    }

    /// 결과에서 이긴 내 컷은 골드 테두리
    private func winBorder(_ c: Cut, _ now: Date) -> Bool {
        guard resultsShown(now), case .player(let s) = c, isMe(s) else { return false }
        return (s.payout ?? 0) > 0 && (s.net ?? 0) > 0
    }

    // MARK: - 딜러 컷

    private func potUnits(_ now: Date) -> Int { units(table.potChips(at: now, instant: reduceMotion), cap: 30) }

    private func dealerContent(_ now: Date, focus: Bool) -> some View {
        let stage = stage(now)
        let pot = table.potChips(at: now, instant: reduceMotion)
        let side = sidePot(now)
        let landedAt = table.flights.filter { $0.toPot && $0.lands <= now }.map(\.lands).max() ?? .distantPast
        let spark = !reduceMotion && now.timeIntervalSince(landedAt) < 0.25
        return ZStack(alignment: .topLeading) {
            GridView(grid: BlackjackArt.dealer(focus: focus, poker: true))
            stageStrip(stage)
            if let tower = BlackjackArt.chipTower(potUnits(now), per: 5) {
                GridView(grid: tower)
                    .offset(x: Self.potCenterX - CGFloat(tower.width), y: Self.potBottom - CGFloat(tower.height) * 2)
            }
            if let side, let tower = BlackjackArt.chipTower(units(side.amount, cap: 10), per: 5, side: true) {
                GridView(grid: tower)
                    .offset(x: 248, y: 40)
            }
            Text("판돈").font(Fonts.small()).foregroundStyle(Theme.muted).offset(x: 204, y: 44)
            Text((side.map { max(0, pot - $0.amount) } ?? pot).formatted(.number)).font(Fonts.mono(2))
                .foregroundStyle(spark ? Theme.goldLight : Theme.gold)
                .glow(Theme.gold, radius: spark ? 6 : 3)
                .fixedSize()
                .offset(x: 204, y: 56)
            if let side {
                Text("사이드 \(side.amount.formatted(.number))").font(Fonts.small()).foregroundStyle(Theme.cyan).offset(x: 204, y: 86)
            }
            if stage == .ante, hand != nil {
                let left = hand?.anteDeadline.map { max(1, Int(max(0, table.local($0).timeIntervalSince(now)).rounded(.up))) } ?? 10
                Text("\(left)").font(Fonts.mono(2)).foregroundStyle(Theme.gold).glow(Theme.gold).fixedSize().offset(x: 14, y: 46)
                Text("앤티 받는 중").font(Fonts.small()).foregroundStyle(Theme.cream).offset(x: 8, y: 74)
            }
            if let line = dealerLine(now) {
                // 긴 말은 오른쪽 끝에 맞춘다 (글자 폭 어림: 한글 12, 그 밖 6, 여백 14)
                let est = CGFloat(line.reduce(0) { $0 + ($1.isASCII ? 6 : 12) } + 14)
                SpeechBubble(text: line, quiet: false).offset(x: min(196, 304 - est), y: 4)
            }
        }
    }

    /// 앤티 › 딜 › 베팅 › 공개: 지금 단계 골드 채움, 지난 단계 `dim`
    private func stageStrip(_ current: Stage) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(["앤티", "딜", "베팅", "공개"].enumerated()), id: \.offset) { i, label in
                let on = i == current.rawValue, past = i < current.rawValue
                Text(label).font(Fonts.small())
                    .foregroundStyle(on ? Theme.bg : past ? Theme.dim : Theme.muted)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(on ? Theme.gold : Theme.bg)
                    .overlay(Rectangle().strokeBorder(on ? Theme.gold : Theme.line, lineWidth: 1))
                    .fixedSize()
            }
        }
        .offset(x: 4, y: 4)
    }

    private struct SidePot { let amount: Int64 }

    /// 올인으로 사이드 팟이 생겼으면 (결과 전)
    private func sidePot(_ now: Date) -> SidePot? {
        guard !done, let pots = state?.pots else { return nil }
        return SidePot(amount: pots.side)
    }

    private func dealerLine(_ now: Date) -> String? {
        switch stage(now) {
        case .ante:
            return "앤티 받습니다"
        case .deal:
            guard let start = table.dealStart else { return nil }
            let e = now.timeIntervalSince(start)
            if e < Self.flipStart + 0.2 { return "카드 갑니다" }
            return e >= Self.lookAt ? "서로 보세요" : nil
        case .bet:
            guard let o = table.options(at: now) else { return nil }
            if o.canCheck { return "체크할 수 있어요" }
            return o.callIsAllIn ? "올인 \(o.stack.formatted(.number))이에요" : "콜 \(o.toCall.formatted(.number))이에요"
        case .reveal:
            guard let e = revealElapsed(now) else { return nil }
            if e < IndianPokerTable.payDelay { return "공개!" }
            return winnerLine
        }
    }

    /// `철수 9가 가져가요` / `8이 가져가요`(내가 이김) / `동점 · 나눠요`
    private var winnerLine: String? {
        guard let s = state, let award = s.awards.first(where: { !$0.refund }) else { return nil }
        if award.seats.count > 1 { return "동점 · 나눠요" }
        guard let seat = s.seats.first(where: { $0.seat == award.seats[0] }), let card = seat.card else { return nil }
        let who = isMe(seat) ? "" : "\(seat.name) "
        return who + Josa.pick("\(card)", "이 가져가요", "가 가져가요")
    }

    // MARK: - 자리 컷

    @ViewBuilder
    private func seatContent(_ c: Cut, slot: Int, myTurn: Bool, now: Date) -> some View {
        let art = CutTable.slotArt[slot]
        let g = CutGeo(art, scale: 2)
        let inner = CutTable.inner(CutTable.slotRects[slot])
        let right = CutTable.isRight(slot)
        switch c {
        case .closed:
            dashedCut("닫힌 자리", color: Theme.dim, inner: inner)
        case .waiting(let m):
            waitingCut(m, slot: slot, inner: inner, right: right)
        case .vacant:
            ZStack(alignment: .topLeading) {
                GridView(grid: BlackjackArt.felt(art, focus: false), scale: 2)
                PixelTag(text: "빈 자리", color: Theme.dim)
                    .frame(width: inner.width - 8, alignment: right ? .trailing : .leading)
                    .offset(x: 4, y: inner.height - 22)
            }
        case .pending(let m):
            let isMine = m.playerId == table.myID
            ZStack(alignment: .topLeading) {
                GridView(grid: BlackjackArt.felt(art, focus: false), scale: 2)
                let p = cardCenter(g)
                Text("?").font(Fonts.mono(2)).foregroundStyle(Theme.dim).position(x: p.x, y: p.y)
                nameTag(name: m.name, mine: isMine, bot: false, inner: inner, right: right)
            }
        case .player(let seat):
            playerCut(seat, g: g, slot: slot, inner: inner, right: right, myTurn: myTurn, now: now)
        }
    }

    /// 카드 가운데 (컷 안쪽 좌표, pt)
    private func cardCenter(_ g: CutGeo) -> CGPoint {
        let c = g.point(n: 17)
        return CGPoint(x: c.x * g.scale, y: c.y * g.scale)
    }

    private func dashedCut(_ text: String, color: Color, inner: CGSize) -> some View {
        Text(text).font(Fonts.body()).foregroundStyle(color)
            .frame(width: inner.width, height: inner.height)
            .overlay(Rectangle().strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [4, 4])).padding(6))
    }

    private func waitingCut(_ m: IPMember, slot: Int, inner: CGSize, right: Bool) -> some View {
        let isMine = m.playerId == table.myID
        return ZStack(alignment: .topLeading) {
            Text("다음 판부터").font(Fonts.body()).foregroundStyle(isMine ? Theme.gold : Theme.muted)
                .frame(width: inner.width, height: inner.height)
                .overlay(Rectangle().strokeBorder(isMine ? Theme.gold : Theme.dim, style: StrokeStyle(lineWidth: 2, dash: [4, 4])).padding(6))
            nameTag(name: m.name, mine: isMine, bot: false, inner: inner, right: right)
        }
    }

    @ViewBuilder
    private func playerCut(_ seat: IPSeat, g: CutGeo, slot: Int, inner: CGSize, right: Bool, myTurn: Bool, now: Date) -> some View {
        let isMine = isMe(seat)
        let focus = myTurn || (active(seat, now) && !isMine)
        let c = cardCenter(g)
        let cardW = 13 * Self.cardScale, cardH = 17 * Self.cardScale
        let cardX = (c.x - cardW / 2).rounded(), cardY = (c.y - cardH / 2).rounded()
        let dim = seat.folded ? 0.4 : 1.0
        ZStack(alignment: .topLeading) {
            GridView(grid: BlackjackArt.felt(g.art, focus: focus), scale: 2)
            seatChips(seat, g: g, right: right, now: now).opacity(dim)
            if let grid = cardGrid(seat, now) {
                GridView(grid: grid, scale: Self.cardScale).offset(x: cardX, y: cardY).opacity(dim)
            }
            if seat.seat == hand?.firstSeat, hand?.phase != .ante, table.dealStart.map({ now >= $0 }) == true {
                Text("선").font(Fonts.small()).foregroundStyle(Theme.bg)
                    .padding(.horizontal, 2).padding(.vertical, 1).background(Theme.gold)
                    .fixedSize().offset(x: cardX - 14, y: cardY)
            }
            nameTag(name: seat.name, mine: isMine, bot: seat.bot, inner: inner, right: right)
            if myTurn {
                Text("내 차례").font(Fonts.bold()).foregroundStyle(Theme.bg)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Theme.gold)
                    .overlay(Rectangle().strokeBorder(Theme.outline, lineWidth: 2))
                    .fixedSize()
                    .frame(width: inner.width - 8, alignment: .trailing)
                    .offset(x: 4, y: 4)
            }
            seatBubble(seat, cardX: cardX, cardY: cardY, cx: c.x, inner: inner, slot: slot, now: now)
            seatResult(seat, center: c, cardY: cardY, now: now)
        }
    }

    // MARK: 낸 칩

    /// 레일 안쪽, 카드 옆에 쌓은 칩 더미 (이번 판에 낸 칩, 4개씩 쌓고 최대 12개) + 금액. 이기면 받은 칩 더미로 바뀐다
    @ViewBuilder
    private func seatChips(_ seat: IPSeat, g: CutGeo, right: Bool, now: Date) -> some View {
        let side: Double = right ? -1 : 1
        let p = g.point(n: 8, t: side * 17)
        let cx = (p.x * 2).rounded(), cy = (p.y * 2).rounded()
        let received = table.receivedChips(seat: seat.seat, at: now)
        let put = table.putChips(seat: seat.seat, at: now)
        if received > 0, let tower = BlackjackArt.chipTower(units(received, cap: 15), per: 5) {
            GridView(grid: tower).offset(x: cx - CGFloat(tower.width), y: cy - CGFloat(tower.height) * 2)
        } else if put > 0, let tower = BlackjackArt.chipTower(units(put, cap: 12), per: 4) {
            GridView(grid: tower).offset(x: cx - CGFloat(tower.width), y: cy - CGFloat(tower.height) * 2)
            Text(put.formatted(.number)).font(Fonts.mono()).foregroundStyle(Theme.gold)
                .padding(.horizontal, 2).background(Theme.outline)
                .fixedSize().position(x: cx, y: cy + 9)
        }
    }

    // MARK: 이름표 · 말풍선

    private func nameTag(name: String, mine: Bool, bot: Bool, inner: CGSize, right: Bool) -> some View {
        HStack(spacing: 2) {
            if bot {
                Text("봇").font(Fonts.small()).foregroundStyle(Theme.bg)
                    .padding(.horizontal, 3).padding(.vertical, 2).background(Theme.dim)
            }
            if mine {
                PixelTag(text: "\(name) (나)", color: Theme.gold, border: Theme.gold, fill: Theme.goldBg)
            } else {
                PixelTag(text: name, color: bot ? Theme.muted : Theme.cream)
            }
        }
        .fixedSize()
        .frame(width: inner.width - 8, alignment: right ? .trailing : .leading)
        .offset(x: 4, y: inner.height - 22)
    }

    private func bubbleText(_ seat: IPSeat, _ seen: IndianPokerTable.SeenAction) -> String? {
        let n = seen.amount.formatted(.number)
        if seen.allIn, seen.action != .fold, seen.action != .timeout, seen.action != .leave { return "올인!" }
        return switch seen.action {
        case .check: "체크"
        case .bet: "베팅 \(n)!"
        case .call: "콜!"
        case .raise: "레이즈 +\(n)!"
        case .fold: "폴드"
        case .timeout: "…폴드"
        case .leave: "…폴드"
        }
    }

    /// 베팅 중 마지막 행동 말풍선: 위 자리는 카드 위, 아래 자리는 카드 옆. 가장 최근 것만 밝고 나머지·폴드는 흐린 크림
    @ViewBuilder
    private func seatBubble(_ seat: IPSeat, cardX: CGFloat, cardY: CGFloat, cx: CGFloat, inner: CGSize, slot: Int, now: Date) -> some View {
        if hand?.phase == .betting, !table.dealing(at: now), let seen = table.actions[seat.seat], now >= seen.at,
           let text = bubbleText(seat, seen) {
            let quiet = table.latestAction != seat.seat || seat.folded
            let right = CutTable.isRight(slot)
            if CutTable.isTop(slot) {
                SpeechBubble(text: text, quiet: quiet)
                    .position(x: cx, y: cardY - 28 + 12)
            } else {
                SpeechBubble(text: text, quiet: quiet, mirrored: right)
                    .frame(width: inner.width - 8, alignment: right ? .trailing : .leading)
                    .offset(x: 4, y: cardY + 2)
            }
        }
    }

    // MARK: 결과

    @ViewBuilder
    private func seatResult(_ seat: IPSeat, center c: CGPoint, cardY: CGFloat, now: Date) -> some View {
        if resultsShown(now), let net = seat.net, let s = state {
            // 도장은 순수익 기준 (블랙잭과 같음): 팟을 받았어도 칩이 늘지 않았으면(사이드 팟만 받고 −) 금액만
            let won = s.winners.contains(seat.seat) && net > 0
            let tie = s.awards.contains { !$0.refund && $0.seats.count > 1 && $0.seats.contains(seat.seat) }
            if won {
                BurstStamp(rx: 20, ry: 12, fill: tie ? .creamDeep : .gold, edge: tie ? .dim : .goldDark,
                           label: tie ? "SPLIT" : "WIN", text: Theme.bg, glowing: !tie)
                    .position(x: c.x, y: c.y)
                MoneyLabel(net: net, minus: "−").position(x: c.x, y: c.y + 29)
            } else if seat.folded {
                MoneyLabel(net: net, minus: "−", suffix: " · 폴드", dashed: true).position(x: c.x, y: cardY + 43)
            } else {
                MoneyLabel(net: net, minus: "−").position(x: c.x, y: cardY + 43)
            }
        }
    }

    @ViewBuilder
    private func winOverlay(_ now: Date) -> some View {
        if let e = revealElapsed(now), e >= IndianPokerTable.payDelay, let me = mine, let payout = me.payout, (me.net ?? 0) > 0,
           let tier = WinTier(payout: payout), let settled {
            WinBurst(tier: tier, amount: payout, start: settled.addingTimeInterval(IndianPokerTable.payDelay),
                     origin: UnitPoint(x: 0.27, y: 0.6))
        }
    }

    // MARK: - 날아가는 것 (카드 · 칩): 컷 사이 틈에선 안 보인다

    private func slotRect(_ seatNumber: Int) -> CGRect { CutTable.slotRects[slot(of: seatNumber)] }

    private func chipPoint(_ seatNumber: Int) -> CGPoint {
        let slot = slot(of: seatNumber)
        let g = CutGeo(CutTable.slotArt[slot], scale: 2)
        let p = g.point(n: 8, t: (CutTable.isRight(slot) ? -1 : 1) * 17)
        let r = slotRect(seatNumber)
        return CGPoint(x: r.minX + 2 + (p.x * 2).rounded() - 6, y: r.minY + 2 + (p.y * 2).rounded() - 8)
    }

    private func flyingLayer(_ now: Date) -> some View {
        var cards: [(grid: PixelGrid, at: CGPoint, p: Double)] = []
        var chips: [(at: CGPoint, side: Bool)] = []
        if !reduceMotion {
            let back = BlackjackArt.card(-1)
            let deck = CGPoint(x: Self.deckOrigin.x + 2, y: Self.deckOrigin.y + 2)
            if hand?.phase != .ante {
                for seat in dealtSeats {
                    guard let start = dealAt(seat) else { continue }
                    let p = now.timeIntervalSince(start) / IndianPokerTable.chipFlight
                    guard p >= 0, p < 1 else { continue }
                    let slot = slot(of: seat.seat)
                    let g = CutGeo(CutTable.slotArt[slot], scale: 2)
                    let c = cardCenter(g)
                    let r = CutTable.slotRects[slot]
                    let to = CGPoint(x: r.minX + 2 + (c.x - 13 * Self.cardScale / 2).rounded(),
                                     y: r.minY + 2 + (c.y - 17 * Self.cardScale / 2).rounded())
                    let e = 1 - (1 - p) * (1 - p)
                    cards.append((back, CGPoint(x: deck.x + (to.x - deck.x) * e, y: deck.y + (to.y - deck.y) * e), p))
                }
            }
            let pot = CGPoint(x: Self.potCenterX + 2 - 6, y: Self.potBottom + 2 - 14)
            for f in table.flights where f.at != .distantPast && f.at <= now && now < f.lands {
                let p = now.timeIntervalSince(f.at) / IndianPokerTable.chipFlight
                let seatPt = chipPoint(f.seat)
                let from = f.toPot ? seatPt : pot, to = f.toPot ? pot : seatPt
                let e = 1 - (1 - p) * (1 - p)
                chips.append((CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e - (sin(e * .pi) * 10).rounded()), false))
            }
        }
        let chip = BlackjackArt.chipStacks([1])
        return ZStack(alignment: .topLeading) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, c in
                GridView(grid: c.grid, scale: Self.cardScale).offset(x: c.at.x.rounded(), y: c.at.y.rounded())
            }
            ForEach(Array(chips.enumerated()), id: \.offset) { _, c in
                GridView(grid: chip, scale: 2).offset(x: c.at.x.rounded(), y: c.at.y.rounded())
            }
        }
        .frame(width: CutTable.size.width, height: CutTable.size.height, alignment: .topLeading)
        .cutMask(rects: [CutTable.dealerRect] + CutTable.slotRects)
        .allowsHitTesting(false)
    }

    // MARK: - 팝업

    /// 앤티 팝업: 블랙잭 베팅 팝업 자리, 꼬리는 내 자리로
    private func antePopup(_ now: Date) -> some View {
        let left = hand?.anteDeadline.map { max(1, Int(max(0, table.local($0).timeIntervalSince(now)).rounded(.up))) } ?? 10
        let afford = wallet(now) >= ante
        return PopupBubble {
            VStack(spacing: 8) {
                HStack {
                    Text("참여할까요?").font(Fonts.bold()).foregroundStyle(Theme.gold)
                    Spacer()
                    Text("\(left)").font(Fonts.mono()).foregroundStyle(Theme.neon)
                }
                Text("앤티 \(ante.formatted(.number))칩을 내면 이번 판에 앉아요. 안 내면 자리에서 일어나요.")
                    .font(Fonts.small()).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Button { Task { await table.ante() } } label: {
                        Text("앤티 \(ante.formatted(.number)) 내기").font(Fonts.bold()).foregroundStyle(Theme.cream)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .pixelBox(fill: Theme.neon, border: Theme.neonDeep)
                            .glow(Theme.neon)
                    }
                    .buttonStyle(.plain)
                    .disabled(table.busy || !afford)
                    .opacity(afford ? 1 : 0.4)
                    Button(action: onBack) {
                        Text("나가기").font(Fonts.body()).foregroundStyle(Theme.muted)
                            .frame(width: 70, height: 32)
                            .pixelBox(fill: Theme.bg, border: Theme.line)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .offset(x: 34, y: 150)
    }

    /// 레이즈(베팅) 팝업: 테이블 위. `최소` · `2배` · `올인` → 금액 → 요약 → 확정
    private func raisePopup(_ o: IPOptions) -> some View {
        let amount = table.clampRaise(table.raiseAmount, o)
        let verb = o.opened ? "레이즈" : "베팅"
        let allIn = amount >= o.allInAmount
        let presets: [(String, Int64, Bool, Bool)] = [
            ("+\(o.minRaise.formatted(.number)) 최소", o.minRaise, !o.raiseIsAllInOnly, false),
            ("+\((o.minRaise * 2).formatted(.number)) 2배", o.minRaise * 2, o.minRaise * 2 < o.allInAmount, false),
            ("올인", o.allInAmount, true, true),
        ]
        return PopupBubble(width: 260, tailX: 34) {
            VStack(spacing: 8) {
                HStack {
                    Text(o.opened ? "얼마 올릴까요?" : "얼마 걸까요?").font(Fonts.bold()).foregroundStyle(Theme.gold)
                    Spacer()
                    Button { table.raising = false } label: {
                        Text("취소").font(Fonts.small()).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 6) {
                    ForEach(presets, id: \.0) { title, value, enabled, isAllIn in
                        let on = amount == value
                        Button { setRaise(value, o) } label: {
                            Text(title).font(Fonts.mono())
                                .foregroundStyle(on ? Theme.gold : isAllIn ? Theme.neon : Theme.cream)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .pixelBox(fill: on ? Theme.goldBg : Theme.bg, border: on ? Theme.gold : isAllIn ? Theme.neon : Theme.line)
                        }
                        .buttonStyle(.plain)
                        .disabled(!enabled)
                        .opacity(enabled ? 1 : 0.4)
                    }
                }
                HStack(spacing: 6) {
                    stepButton("−10") { setRaise(amount - 10, o) }
                    raiseField(amount, o)
                    stepButton("+10") { setRaise(amount + 10, o) }
                }
                Text(raiseSummary(o, amount: amount, allIn: allIn)).font(Fonts.small()).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button { Task { await table.confirmRaise(at: .now) } } label: {
                    Text(allIn ? "올인 \(o.stack.formatted(.number))"
                         : o.opened ? "\(verb) \((o.toCall + amount).formatted(.number))" : "\(verb) \(amount.formatted(.number))")
                        .font(Fonts.bold()).foregroundStyle(Theme.bg)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .pixelBox(fill: Theme.gold, border: Theme.goldDark)
                }
                .buttonStyle(.plain)
                .disabled(table.busy)
            }
        }
        .offset(x: 26, y: 112)
    }

    private func raiseSummary(_ o: IPOptions, amount: Int64, allIn: Bool) -> String {
        let total = o.toCall + amount
        let rest = max(0, o.stack - total).formatted(.number)
        if allIn { return "가진 칩 \(o.stack.formatted(.number)) 전부 · 올인은 낸 만큼만 가져가요" }
        if o.opened {
            return "콜 \(o.toCall.formatted(.number)) + 올림 \(amount.formatted(.number)) = \(total.formatted(.number)) 걸기 · 남는 칩 \(rest)"
        }
        return "\(amount.formatted(.number)) 걸기 · 남는 칩 \(rest)"
    }

    private func setRaise(_ value: Int64, _ o: IPOptions) {
        table.raiseAmount = table.clampRaise(value, o)
        raiseText = "\(table.raiseAmount)"
    }

    private func stepButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Fonts.mono()).frame(width: 36, height: 28).pixelBox(fill: Theme.bg, border: Theme.line)
        }
        .buttonStyle(.plain)
    }

    /// 직접 입력. 엔터나 다른 곳을 누르면 허용 범위로 맞춘다. 스냅샷은 TextField를 못 그려서 글자만
    @ViewBuilder
    private func raiseField(_ amount: Int64, _ o: IPOptions) -> some View {
        Group {
            if snapshotting {
                Text(amount.formatted(.number)).font(Fonts.mono(2)).foregroundStyle(Theme.gold)
            } else {
                TextField("", text: $raiseText)
                    .textFieldStyle(.plain)
                    .font(Fonts.mono(2))
                    .foregroundStyle(Theme.gold)
                    .multilineTextAlignment(.center)
                    .focused($raiseFocused)
                    .onAppear { raiseText = "\(amount)" }
                    .onChange(of: raiseText) { _, text in
                        let digits = text.filter(\.isNumber)
                        if digits != text { raiseText = digits }
                        if let v = Int64(digits) { table.raiseAmount = v }
                    }
                    .onSubmit { setRaise(table.raiseAmount, o) }
                    .onChange(of: raiseFocused) { _, focused in if !focused { setRaise(table.raiseAmount, o) } }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
        .background(Theme.bg)
        .overlay(Rectangle().strokeBorder(Theme.gold, lineWidth: 2))
    }

    // MARK: - 아래 영역 (76pt)

    @ViewBuilder
    private func bottomArea(_ now: Date) -> some View {
        if state?.hand == nil {
            InfoBox(text: "곧 시작해요 · 앤티를 받는 중", color: Theme.muted)
        } else if table.waitingNextHand {
            InfoBox(text: "다음 판부터 앉아요 · 앤티는 그때", color: Theme.muted)
        } else {
            switch stage(now) {
            case .ante: anteInfo(now)
            case .deal: dealInfo(now)
            case .bet: betArea(now)
            case .reveal: resultArea(now)
            }
        }
    }

    private func names(_ list: [String]) -> String { list.joined(separator: " · ") }

    @ViewBuilder
    private func anteInfo(_ now: Date) -> some View {
        if table.needsAnte(at: now) {
            let who = dealtSeats.filter { !isMe($0) && table.putChips(seat: $0.seat, at: now) > 0 }.map(\.name)
            InfoBox(text: who.isEmpty ? "앤티 받는 중" : "\(names(who)) 앤티 냈어요", color: Theme.muted)
        } else if mine != nil {
            let waiting = state?.membersWithoutAnte.filter { $0.playerId != table.myID }.map(\.name) ?? []
            InfoBox(text: waiting.isEmpty ? "앤티 냈어요 · 모두 냈어요, 곧 딜" : "앤티 냈어요 · \(names(waiting)) 기다리는 중",
                    color: Theme.gold, gold: true)
        } else {
            InfoBox(text: "앤티 마감 · 자리를 정리하는 중", color: Theme.muted)
        }
    }

    @ViewBuilder
    private func dealInfo(_ now: Date) -> some View {
        let look = table.dealStart.map { now.timeIntervalSince($0) >= Self.lookAt } ?? false
        InfoBox(text: look ? "상대 카드를 보세요 · 곧 베팅" : "카드 받는 중 · 내 카드만 안 보여요", color: Theme.gold, gold: true)
    }

    @ViewBuilder
    private func betArea(_ now: Date) -> some View {
        VStack(spacing: 6) {
            orderLine(now)
            if myTurn(now) {
                actionBar(now)
            } else {
                waitBox(now)
            }
        }
    }

    /// 순서 줄: 첫 행동 자리부터 한 바퀴. 지금 차례 네온, 폴드한 사람 `dim`
    private func orderLine(_ now: Date) -> some View {
        let first = hand?.firstSeat ?? 1
        let ordered = seats.sorted { ((($0.seat - first) % capacity) + capacity) % capacity < ((($1.seat - first) % capacity) + capacity) % capacity }
        let turn = turnSeat(now)
        return HStack(spacing: 4) {
            Text("순서").foregroundStyle(Theme.dim)
            ForEach(Array(ordered.enumerated()), id: \.offset) { i, s in
                let color: Color = s.seat == turn ? Theme.neon : s.folded ? Theme.dim : Theme.cream
                Text((i > 0 ? "› " : "") + (isMe(s) ? "나" : s.name)).foregroundStyle(color)
            }
            Spacer()
            Text(clockText(now)).font(Fonts.mono()).foregroundStyle(myTurn(now) ? Theme.neon : Theme.muted)
        }
        .font(Fonts.small())
    }

    private func secondsLeft(_ deadline: Date?, _ now: Date) -> Int {
        deadline.map { Int(max(0, table.local($0).timeIntervalSince(now)).rounded(.up)) } ?? 0
    }

    private func clockText(_ now: Date) -> String {
        guard let seat = turnSeat(now), let s = seats.first(where: { $0.seat == seat }) else { return "" }
        if isMe(s) { return "내 차례 \(secondsLeft(hand?.turnDeadline, now))초" }
        if s.bot { return "\(s.name) 고르는 중" }
        return "\(s.name) \(secondsLeft(hand?.turnDeadline, now))초"
    }

    /// 10칸 타이머(2초에 한 칸, 5초 이하 네온) + 폴드 · 체크/콜/올인 · 베팅/레이즈
    private func actionBar(_ now: Date) -> some View {
        let o = table.options(at: now)
        let left = max(0, hand?.turnDeadline.map { table.local($0).timeIntervalSince(now) } ?? 0)
        let ready = o != nil && !table.busy
        let callTitle: String = {
            guard let o else { return "체크" }
            if o.canCheck { return "체크" }
            if o.callIsAllIn { return "올인 \(o.stack.formatted(.number))" }
            return "콜 \(o.toCall.formatted(.number))"
        }()
        return VStack(spacing: 6) {
            TimerCells(lit: Int((left / 2).rounded(.up)), total: 10, urgent: left <= 5)
            HStack(spacing: 6) {
                actionButton("폴드", fill: Theme.cream, border: Theme.creamDeep, text: Theme.bg) { await table.act(.fold) }
                actionButton(callTitle, fill: Theme.neon, border: Theme.neonDeep, text: Theme.cream, glow: true) {
                    await table.act(o?.canCheck == true ? .check : .call)
                }
                actionButton(o?.opened == false ? "베팅" : "레이즈", fill: Theme.gold, border: Theme.goldDark, text: Theme.bg) {
                    table.openRaise(at: .now)
                    raiseText = "\(table.raiseAmount)"
                }
                .disabled(!(o?.canRaise ?? false))
                .opacity(o?.canRaise ?? false ? 1 : 0.4)
            }
            .disabled(!ready)
            .opacity(ready ? 1 : 0.4)
        }
    }

    private func actionButton(_ title: String, fill: Color, border: Color, text: Color, glow: Bool = false,
                              action: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(title).font(Fonts.bold()).foregroundStyle(text).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 40)
                .pixelBox(fill: fill, border: border)
                .modifier(OptionalGlow(color: glow ? fill : nil))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func waitBox(_ now: Date) -> some View {
        if let me = mine {
            if me.lastAction == .timeout {
                InfoBox(text: "시간이 지나 폴드했어요", color: Theme.neon, neon: true)
            } else if me.folded {
                InfoBox(text: "폴드했어요 · 결과를 기다려요", color: Theme.muted)
            } else if turnSeat(now) == nil {
                InfoBox(text: acted(me) ? "\(myActionText(me)) · 모두 맞췄어요, 공개!" : "곧 공개해요", color: Theme.gold, gold: true)
            } else if acted(me) {
                InfoBox(text: "\(myActionText(me)) · 다른 사람 차례", color: Theme.gold, gold: true)
            } else {
                let bet = hand?.currentBet ?? 0
                InfoBox(text: "\(bet > 0 ? "지금 베팅 \(bet.formatted(.number))" : "아직 아무도 안 걸었어요") · 내 차례는 \(myPlace)번째",
                        color: Theme.muted)
            }
        }
    }

    private func acted(_ me: IPSeat) -> Bool { me.lastAction != nil && me.lastAction != .timeout }

    private func myActionText(_ me: IPSeat) -> String {
        let n = (me.lastAmount ?? 0).formatted(.number)
        if me.allIn { return "올인 \(n)" }
        return switch me.lastAction {
        case .bet: "베팅 \(n)"
        case .raise: "레이즈"
        case .call: "콜 \(n)"
        case .check: "체크"
        default: ""
        }
    }

    /// 이번 판 순서에서 내 번째 (첫 행동 자리부터)
    private var myPlace: Int {
        guard let me = mine else { return 1 }
        let first = hand?.firstSeat ?? 1
        let order = seats.sorted { ((($0.seat - first) % capacity) + capacity) % capacity < ((($1.seat - first) % capacity) + capacity) % capacity }
        return (order.firstIndex { $0.seat == me.seat } ?? 0) + 1
    }

    // MARK: 결과

    @ViewBuilder
    private func resultArea(_ now: Date) -> some View {
        if !resultsShown(now) {
            InfoBox(text: "공개!", color: Theme.gold, gold: true)
        } else if let me = mine, let net = me.net, let s = state {
            VStack(spacing: 6) {
                HStack {
                    Text(resultLine(me, in: s)).font(Fonts.body()).foregroundStyle(Theme.gold)
                    Spacer()
                    Text(net > 0 ? "+\(net.formatted(.number))" : net < 0 ? "−\((-net).formatted(.number))" : "±0")
                        .font(Fonts.mono(2))
                        .foregroundStyle(net > 0 ? Theme.green : net < 0 ? Theme.dim : Theme.muted)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .pixelBox(fill: Theme.goldBg, border: Theme.gold)
                .modifier(OptionalGlow(color: net > 0 ? Theme.gold : nil))
                Text(resultSub(in: s, now)).font(Fonts.small()).foregroundStyle(Theme.muted)
            }
        } else {
            InfoBox(text: "다음 판 앤티까지 \(secondsLeft(hand?.nextAt, now))초", color: Theme.muted)
        }
    }

    private func displayName(_ seat: Int, in s: IPState) -> String {
        seat == s.mySeat?.seat ? "나" : s.seats.first { $0.seat == seat }?.name ?? "?"
    }

    /// 내 결과 한 줄: `8 · 제일 높았어요` / `9였는데…`(폴드) / 사이드 팟만 받았으면 그렇게
    private func resultLine(_ me: IPSeat, in s: IPState) -> String {
        let card = me.card.map(String.init) ?? "?"
        if me.folded { return Josa.pick(card, "이었는데…", "였는데…") }
        let won = s.awards.filter { !$0.refund }
        let mineWon = won.enumerated().filter { $0.element.seats.contains(me.seat) }
        if let first = mineWon.first {
            if won.count > 1, mineWon.count == 1 {
                let pot = first.offset == 0 ? "메인" : "사이드"
                let net = me.net ?? 0
                if net == 0 { return "\(pot) 팟을 받았어요 · 본전" }
                if net < 0 { return "\(pot) 팟 \((me.payout ?? 0).formatted(.number))칩을 받았어요" }
                return "\(pot) 팟을 받았어요"
            }
            if first.element.seats.count > 1 { return "\(card) · 동점, 나눠요" }
            return "\(card) · 제일 높았어요"
        }
        if let w = won.first?.seats.first, let top = s.seats.first(where: { $0.seat == w }) {
            return "\(card) · \(top.name) \(top.card.map(String.init) ?? "?")에 졌어요"
        }
        return "내 카드 \(card)"
    }

    /// `도윤은 9였지만 폴드했어요 · 다음 판 앤티까지 6초`
    private func resultSub(in s: IPState, _ now: Date) -> String {
        let top = s.winners.compactMap { w in s.seats.first { $0.seat == w }?.card }.max() ?? 0
        var parts: [String] = []
        if let folded = s.seats.filter({ $0.folded && ($0.card ?? 0) > top }).max(by: { ($0.card ?? 0) < ($1.card ?? 0) }), let card = folded.card {
            parts.append("\(Josa.topic(displayName(folded.seat, in: s))) \(Josa.pick("\(card)", "이었지만", "였지만")) 폴드했어요")
        }
        parts.append("다음 판 앤티까지 \(secondsLeft(hand?.nextAt, now))초")
        return parts.joined(separator: " · ")
    }

    // MARK: - 소리

    private struct SoundCue: Equatable {
        let effect: GameAudio.Effect
        let time: Date
        let volume: Float
    }

    /// 지금까지 지난 소리 시점 중 가장 마지막 것. 값이 바뀔 때만 소리를 낸다 (카드 도착·뒤집기, 남의 앤티 칩)
    private func soundCue(_ now: Date) -> SoundCue? {
        var cues: [SoundCue] = []
        for seat in dealtSeats {
            if let at = dealAt(seat) {
                cues.append(SoundCue(effect: .card, time: at.addingTimeInterval(IndianPokerTable.chipFlight), volume: isMe(seat) ? 1 : 0.55))
            }
            if !isMe(seat), let at = flipAt(seat) { cues.append(SoundCue(effect: .card, time: at, volume: 0.55)) }
        }
        if let settled { cues.append(SoundCue(effect: .card, time: settled.addingTimeInterval(IndianPokerTable.myFlipDelay), volume: 1)) }
        for f in table.flights where f.kind == .ante && f.at != .distantPast && f.seat != mine?.seat {
            cues.append(SoundCue(effect: .chips, time: f.at, volume: 0.55))
        }
        return cues.filter { $0.time <= now }.max { $0.time < $1.time }
    }
}
