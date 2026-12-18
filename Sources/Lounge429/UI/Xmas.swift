import SwiftUI

// 크리스마스 시즌 연출. 서버 `client_policy.season`이 켜져 있고 종료 시각 전일 때만 쓴다.
// 꺼져 있으면 어떤 화면도 이 파일의 그림을 그리지 않는다 (지금 앱과 같은 모습).

extension EnvironmentValues {
    /// 크리스마스 테마. RootView·스냅샷이 넣는다
    @Entry var xmas = false
}

// MARK: - 스프라이트 (12×12, Theme 토큰만)

extension Sprites {
    private static let xmasBase: [Character: Color] = [
        "k": Theme.outline, "R": Theme.neon, "W": Theme.cream, "Y": Theme.gold,
        "G": Theme.felt, "d": Theme.line, "g": Theme.green, "F": Theme.feltLine,
        "b": Theme.goldDark, "L": Theme.goldLight, "D": Theme.neonDeep,
    ]

    /// 체리 → 방울 두 알 (체리 실루엣 그대로, 가지 대신 솔잎 줄)
    static let ornament = PixelSprite(rows: [
        "............",
        "gGgGgGgGgGgG",
        "..k......k..",
        ".kbk....kbk.",
        "kRRRk..kgggk",
        "kRWRk..kgWgk",
        "kRRRk..kgggk",
        "kRRRk..kgGgk",
        ".kkk....kkk.",
        "............",
        "............",
        "............",
    ], palette: xmasBase)

    /// 벨 → 징글벨 (꼭대기에 빨간 리본)
    static let jingleBell = PixelSprite(rows: [
        ".RR..kk..RR.",
        ".RRRkYYkRRR.",
        "...kYYYYk...",
        "...kYWYYk...",
        "..kYWYYYYk..",
        "..kYYYYYYk..",
        "..kYYYYYYk..",
        ".kYYYYYYYYk.",
        "kkkkkkkkkkkk",
        ".....kk.....",
        "....kYYk....",
        ".....kk.....",
    ], palette: xmasBase)

    /// BAR → 트리 (별 + 3단 + 방울 + 줄기)
    static let tree = PixelSprite(rows: [
        ".....YY.....",
        "....YYYY....",
        ".....gF.....",
        "....ggFF....",
        "...gRgFFF...",
        "....ggFF....",
        "...gggFYF...",
        "..gggFFFFF..",
        "...gYgFFF...",
        ".ggggFFFRFF.",
        "gggggFFFFFFF",
        ".....bb.....",
    ], palette: xmasBase)

    /// 7 → 산타 (모자 네온, 챙·수염 크림, 얼굴 goldLight, 코 neonDeep)
    static let santa = PixelSprite(rows: [
        "......RRR.WW",
        "....RRRRRRWW",
        "...RRRRRRR..",
        "..WWWWWWWW..",
        "..LLLLLLLL..",
        "..LkLLLLkL..",
        ".WLLLDDLLLW.",
        ".WWWWWWWWWW.",
        ".WWWWLLWWWW.",
        "..WWWWWWWW..",
        "...WWWWWW...",
        ".....WW.....",
    ], palette: xmasBase)

    /// 429 배지 위 빈 두 줄에 산타 모자
    static let s429Xmas = badge("429", border: Theme.neon, digit: Theme.gold, top: [".RRRRW......", "WWWWWW......"])
    /// 500 배지 윗선에 쌓인 눈
    static let err500Xmas = badge("500", border: Theme.neon, digit: Theme.cream, top: ["............", ".WW.WWW..WW."])

    /// 로비 간판 옆 작은 트리 (7×9, ×2)
    static let signTree = PixelSprite(rows: [
        "...Y...",
        "..YYY..",
        "...g...",
        "..gFg..",
        ".gRgFF.",
        "..gFg..",
        ".ggYFF.",
        "ggFgRFF",
        "...b...",
    ], palette: xmasBase)

    /// 선물 상자: 초록 상자 + 네온 리본
    static let gift = PixelSprite(rows: giftLidRows + giftBodyRows, palette: xmasBase)
    static let giftLid = PixelSprite(rows: giftLidRows, palette: xmasBase)
    static let giftBody = PixelSprite(rows: giftBodyRows, palette: xmasBase)
    private static let giftLidRows = [
        "...RR..RR...",
        "..R..RR..R..",
        "...RRRRRR...",
        "kkkkkRRkkkkk",
        "kgggGRRgGGGk",
        "kkkkkRRkkkkk",
    ]
    private static let giftBodyRows = [
        ".kggGRRgGGk.",
        ".kgGGRRGGGk.",
        ".kgGGRRGGGk.",
        ".kgGGRRGGGk.",
        ".kGGGRRGGGk.",
        ".kkkkkkkkkk.",
    ]
}

extension SlotSymbol {
    /// 시즌 그림. 심볼 ID와 서버 문자열은 그대로 두고 그림만 바꾼다
    func sprite(xmas: Bool) -> PixelSprite {
        guard xmas else { return sprite }
        switch self {
        case .cherry: return Sprites.ornament
        case .bell: return Sprites.jingleBell
        case .bar: return Sprites.tree
        case .seven: return Sprites.santa
        case .s429: return Sprites.s429Xmas
        case .err500: return Sprites.err500Xmas
        default: return sprite
        }
    }

    func label(xmas: Bool) -> String {
        guard xmas else { return label }
        switch self {
        case .cherry: return "방울"
        case .bell: return "징글벨"
        case .bar: return "트리"
        case .seven: return "산타"
        default: return label
        }
    }
}

// MARK: - 눈

/// 결정적인 의사 난수 (같은 시드 → 같은 눈, 스냅샷이 매번 같다)
private struct XmasRandom {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE5_E9B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 천천히 내리는 픽셀 눈. 시간만으로 위치가 정해져 상태가 없다.
/// 큰 송이(2pt, 크림)는 초당 10pt, 작은 송이(1pt, muted)는 5pt. 정수 pt로만 움직인다
struct XmasSnowfall: View {
    /// 동작 줄이기면 고정 시각을 넣어 멈춘 눈을 그린다
    let time: TimeInterval
    var count = 30
    var seed: UInt64 = 9

    var body: some View {
        Canvas { ctx, size in
            let w = max(1, Int(size.width)), h = Int(size.height) + 20
            for i in 0..<count {
                var r = XmasRandom(state: seed &* 1_000_003 &+ UInt64(i))
                let big = r.next() % 10 < 4
                let speed: Double = big ? 10 : 5
                let x0 = Double(r.next() % UInt64(w))
                let y0 = Double(r.next() % UInt64(h))
                let phase = Double(r.next() % 628) / 100
                let y = Int((y0 + time * speed).truncatingRemainder(dividingBy: Double(h))) - 10
                let x = ((Int(x0) + Int((2 * sin(time * 0.6 + phase)).rounded())) % w + w) % w
                let s: CGFloat = big ? 2 : 1
                ctx.fill(Path(CGRect(x: CGFloat(x), y: CGFloat(y), width: s, height: s)),
                         with: .color(big ? Theme.cream : Theme.muted))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 바닥에 쌓인 눈. 모양은 고정 (가로 위치로만 정해진다)
struct XmasSnowPile: View {
    static let maxHeight = 12

    var body: some View {
        Canvas { ctx, size in
            let m = Double(Self.maxHeight)
            let bottom = size.height
            for x in 0..<Int(size.width) {
                let d = Double(x)
                let v = m * 0.55 + m * 0.3 * sin(d / 19 + 1.3) + m * 0.2 * sin(d / 7.3 + 0.4)
                let h = CGFloat(min(Self.maxHeight, max(1, Int(v.rounded()))))
                ctx.fill(Path(CGRect(x: CGFloat(x), y: bottom - h, width: 1, height: h)), with: .color(Theme.cream))
                ctx.fill(Path(CGRect(x: CGFloat(x), y: bottom - 1, width: 1, height: 1)), with: .color(Theme.creamDeep))
            }
        }
        .frame(height: CGFloat(Self.maxHeight))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 꼬마전구

/// 처진 전선 한 자락 + 꼬마전구. 두 무리가 0.7초마다 번갈아 켜지고, 6번째 전구는 "9"처럼 접촉 불량.
/// 동작 줄이기면 전부 켜진 채
struct XmasLights: View {
    let time: TimeInterval
    var still = false
    /// 가운데가 처지는 깊이 (pt)
    var droop = 7
    /// 전구 3×4, 9pt 간격. 0이면 2×3 / 간격 26pt의 작은 전구 (슬롯 기계 윗변)
    var small = false
    /// 색 순서를 이어 가기 위한 첫 전구 번호
    var first = 0

    private static let colors: [(on: Color, off: Color)] = [
        (Theme.neon, Theme.neonDeep), (Theme.green, Theme.felt), (Theme.gold, Theme.bulbOff), (Theme.cyan, Theme.cyanBg),
    ]

    var body: some View {
        Canvas { ctx, size in
            let w = Int(size.width)
            guard w > 4 else { return }
            func y(_ x: Int) -> Int {
                let t = Double(x) / Double(w - 1)
                return Int((Double(droop) * 4 * t * (1 - t)).rounded())
            }
            for x in 0..<w {
                ctx.fill(Path(CGRect(x: x, y: y(x), width: 1, height: 1)), with: .color(Theme.dim))
            }
            let phase = Int(time / 0.7)
            let step = small ? w / 4 : 9
            let start = small ? step : 5
            let (bw, bh) = small ? (2, 3) : (3, 4)
            var i = 0
            var x = start
            while x < w - 3 {
                let n = first + i
                var on = still || (n + phase) % 2 == 0
                if n == 5 && !still { on = Neon.brokenTube(at: time) == .on && Neon.sign(at: time + 1.3) == .on }
                let c = Self.colors[n % Self.colors.count]
                let by = y(x)
                ctx.fill(Path(CGRect(x: x, y: by + 1, width: bw, height: 1)), with: .color(Theme.dim))
                let bulb = Path(CGRect(x: x, y: by + 2, width: bw, height: bh))
                if on {
                    ctx.drawLayer { layer in
                        layer.addFilter(.shadow(color: c.on.opacity(0.7), radius: 2))
                        layer.fill(bulb, with: .color(c.on))
                    }
                } else {
                    ctx.fill(bulb, with: .color(c.off))
                }
                i += 1
                x += step
            }
        }
        .frame(height: CGFloat(droop + (small ? 6 : 7)))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 이 폭에 들어가는 전구 수 (다음 자락의 색을 이어 가기 위해)
    static func count(width: CGFloat) -> Int {
        let w = Int(width)
        return w > 8 ? (w - 3 - 5 + 8) / 9 : 0
    }
}

/// 슬롯 기계 윗변: 쌓인 눈 + 네 자락의 작은 전선 (위 테두리에 걸친다)
struct XmasMachineTop: View {
    let time: TimeInterval
    var still = false
    /// 테두리 위로 올라오는 눈 높이
    static let capHeight: CGFloat = 4

    var body: some View {
        VStack(spacing: 0) {
            Canvas { ctx, size in
                for x in 3..<max(3, Int(size.width) - 3) {
                    let d = Double(x)
                    let h = max(0, Int((2 + 1.4 * sin(d / 9) + sin(d / 3.3)).rounded()))
                    guard h > 0 else { continue }
                    let hh = CGFloat(min(h, Int(Self.capHeight)))
                    ctx.fill(Path(CGRect(x: CGFloat(x), y: Self.capHeight - hh, width: 1, height: hh)), with: .color(Theme.cream))
                }
            }
            .frame(height: Self.capHeight)
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { i in
                    XmasLights(time: time, still: still, droop: 2, small: true, first: i * 3)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 슬롯 연출

/// 500 글리치를 눈보라로: 크림·시안 대각선 눈발 (프레임마다 바뀜)
struct XmasBlizzard: View {
    let seed: Int
    let time: Date

    var body: some View {
        Canvas { ctx, size in
            let frame = Int(time.timeIntervalSinceReferenceDate * 20)
            let colors = [Theme.cream, Theme.cyan, Theme.cream, Theme.muted]
            for k in 0..<22 {
                var x = UInt64(truncatingIfNeeded: frame &* 2654435761 &+ k &* 40503 &+ seed &* 9973)
                x ^= x << 13; x ^= x >> 7; x ^= x << 17
                let px = Int(x % UInt64(max(1, size.width - 10)))
                let py = Int((x >> 16) % UInt64(max(1, size.height - 6)))
                let len = 2 + Int((x >> 32) % 4)
                let color = colors[Int((x >> 40) % UInt64(colors.count))]
                for s in 0..<len {
                    ctx.fill(Path(CGRect(x: px + s * 2, y: py + s, width: 2, height: 1)), with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// 당첨 때 금화와 함께 당첨선에서 터지는 눈송이·4점 반짝이. 시작 시각만 받아 시간으로 그린다
struct XmasWinSnow: View {
    let tier: WinTier
    let start: Date
    var origin: UnitPoint = .center

    var body: some View {
        let active = Date() < start.addingTimeInterval(tier.duration)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let e = context.date.timeIntervalSince(start)
            if e >= 0, e < tier.duration {
                Canvas { ctx, size in
                    let ox = size.width * origin.x, oy = size.height * origin.y
                    let flakes = tier == .win ? 10 : 20
                    for i in 0..<(flakes + 8) {
                        var r = XmasRandom(state: 77 &+ UInt64(i))
                        let angle = -Double.pi * (0.1 + 0.8 * Double(r.next() % 1000) / 1000)
                        let speed = 40 + 90 * Double(r.next() % 1000) / 1000
                        let side: Double = r.next() % 2 == 0 ? -1 : 1
                        let vx = cos(angle) * speed * side, vy = sin(angle) * speed
                        let big = r.next() % 2 == 0
                        let ph = Double(r.next() % 600) / 100
                        if i < flakes {
                            // 터져 나갔다가 공기 저항으로 금방 느려져 천천히 내려온다
                            let d = 1 - exp(-e * 3.2)
                            let x = (ox + vx * 0.45 * d + sin(e * 2 + ph) * 3).rounded()
                            let y = (oy + vy * 0.45 * d + 14 * e).rounded()
                            let s: CGFloat = big ? 2 : 1
                            ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Theme.cream))
                        } else {
                            guard Int(e * 8 + ph) % 3 != 0 else { continue }
                            let d = 1 - exp(-e * 4)
                            let x = (ox + vx * 0.5 * d).rounded(), y = (oy + vy * 0.5 * d).rounded()
                            let c = big ? Theme.gold : Theme.cream
                            ctx.fill(Path(CGRect(x: x, y: y - 2, width: 1, height: 5)), with: .color(c))
                            ctx.fill(Path(CGRect(x: x - 2, y: y, width: 5, height: 1)), with: .color(c))
                        }
                    }
                }
                .opacity(min(1, max(0, (tier.duration - e) / (tier.duration * 0.2))))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 선물 상자

/// 로비 지갑 아래 선물 상자. 누르면 서버가 금액을 정해 지급하고, 받은 금액을 잠깐 보여 준다
struct XmasGiftCard: View {
    enum State: Equatable {
        case closed
        /// 서버 응답을 기다리는 중 (상자가 흔들린다)
        case opening
        case opened(Int64)
    }

    static let revealSeconds: TimeInterval = 5

    let state: State
    let now: Date
    var onOpen: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                box
                VStack(alignment: .leading, spacing: 3) {
                    switch state {
                    case .closed, .opening:
                        Text("선물 상자 1개").font(Fonts.bold()).foregroundStyle(Theme.gold)
                        Text(state == .opening ? "여는 중…" : "12/25까지 · 산타가 두고 감")
                            .font(Fonts.small()).foregroundStyle(Theme.muted)
                    case .opened(let amount):
                        Text("+\(amount.formatted(.number))").font(Fonts.mono(2)).foregroundStyle(Theme.gold)
                            .glow(Theme.gold)
                        Text("메리 크리스마스 · 칩에 더했어요").font(Fonts.small()).foregroundStyle(Theme.gold)
                    }
                }
                Spacer(minLength: 0)
                if state == .closed {
                    Text("열기")
                        .font(Fonts.bold()).foregroundStyle(Theme.bg)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.gold)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .pixelBox(fill: Theme.goldBg, border: Theme.gold)
            .glow(Theme.gold, radius: 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state != .closed)
        .accessibilityLabel(state == .closed ? "선물 상자 열기" : "선물 상자")
    }

    /// 닫힘 → (기다리는 동안) 좌우 흔들림 12fps → 뚜껑이 벗겨지고 칩
    private var box: some View {
        Canvas { ctx, _ in
            func draw(_ s: PixelSprite, x: CGFloat, y: CGFloat, k: CGFloat) {
                for (ry, row) in s.rows.enumerated() {
                    for (rx, ch) in row.enumerated() {
                        guard let c = s.palette[ch] else { continue }
                        ctx.fill(Path(CGRect(x: x + CGFloat(rx) * k, y: y + CGFloat(ry) * k, width: k, height: k)), with: .color(c))
                    }
                }
            }
            switch state {
            case .closed:
                draw(Sprites.gift, x: 3, y: 8, k: 3)
            case .opening:
                let shake: [CGFloat] = [-2, 2, -2, 0]
                let dx = reduceMotion ? 0 : shake[Int(now.timeIntervalSinceReferenceDate * 12) % shake.count]
                draw(Sprites.gift, x: 3 + dx, y: 8, k: 3)
            case .opened:
                draw(Sprites.giftBody, x: 3, y: 26, k: 3)
                draw(Sprites.chip, x: 9, y: 4, k: 2)
            }
        }
        .frame(width: 42, height: 44)
    }
}
