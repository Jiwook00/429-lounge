import LoungeNet
import SwiftUI

/// 블랙잭 도트 그림. 시안(Claude Design "429 Lounge 블랙잭 시안")의 격자 코드를 그대로 옮겼다.
/// 문자 격자 대신 칸마다 색 번호를 담아 계산으로 만든다 (펠트 곡선, 버스트처럼 모양을 수식으로 그리는 것들).
enum Ink: UInt8, Sendable {
    case clear, bg, panel, line, felt, feltLine, gold, goldBg, goldLight, goldDark
    case neon, neonDeep, cream, creamDeep, muted, dim, green, outline, cyan, cyanBg

    var color: Color {
        switch self {
        case .clear: .clear
        case .bg: Theme.bg
        case .panel: Theme.panel
        case .line: Theme.line
        case .felt: Theme.felt
        case .feltLine: Theme.feltLine
        case .gold: Theme.gold
        case .goldBg: Theme.goldBg
        case .goldLight: Theme.goldLight
        case .goldDark: Theme.goldDark
        case .neon: Theme.neon
        case .neonDeep: Theme.neonDeep
        case .cream: Theme.cream
        case .creamDeep: Theme.creamDeep
        case .muted: Theme.muted
        case .dim: Theme.dim
        case .green: Theme.green
        case .outline: Theme.outline
        case .cyan: Theme.cyan
        case .cyanBg: Theme.cyanBg
        }
    }
}

/// 색 번호 격자. 정수 배율로만 그린다 (DESIGN.md §5)
struct PixelGrid: Sendable {
    let width: Int
    let height: Int
    var cells: [Ink]

    init(width: Int, height: Int, fill: Ink = .clear) {
        self.width = width
        self.height = height
        cells = Array(repeating: fill, count: width * height)
    }

    subscript(x: Int, y: Int) -> Ink {
        get { cells[y * width + x] }
        set { if x >= 0, y >= 0, x < width, y < height { cells[y * width + x] = newValue } }
    }

    init(rows: [String], map: [Character: Ink]) {
        self.init(width: rows.map(\.count).max() ?? 0, height: rows.count)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() { if let ink = map[ch] { self[x, y] = ink } }
        }
    }

    func mirrored() -> PixelGrid {
        var g = PixelGrid(width: width, height: height)
        for y in 0..<height { for x in 0..<width { g[width - 1 - x, y] = self[x, y] } }
        return g
    }

    /// 가로를 절반으로 눌러 카드 뒤집는 중간 프레임을 만든다 (가운데 정렬)
    func squeezed() -> PixelGrid {
        let half = (width + 1) / 2, off = (width - half) / 2
        var g = PixelGrid(width: width, height: height)
        for y in 0..<height { for i in 0..<half { g[off + i, y] = self[min(width - 1, i * 2), y] } }
        return g
    }

    /// 다른 격자를 (ox, oy)에 덮어 찍는다 (투명 칸은 건너뜀)
    mutating func stamp(_ other: PixelGrid, x ox: Int, y oy: Int) {
        for y in 0..<other.height { for x in 0..<other.width where other[x, y] != .clear { self[ox + x, oy + y] = other[x, y] } }
    }
}

/// 같은 색이 이어진 칸을 한 사각형으로 합쳐 그린다
struct GridView: View {
    let grid: PixelGrid
    var scale: CGFloat = 2

    var body: some View {
        Canvas { ctx, _ in GridView.draw(grid, in: &ctx, scale: scale) }
            .frame(width: CGFloat(grid.width) * scale, height: CGFloat(grid.height) * scale)
    }

    static func draw(_ grid: PixelGrid, in ctx: inout GraphicsContext, scale: CGFloat, origin: CGPoint = .zero) {
        for y in 0..<grid.height {
            var x = 0
            while x < grid.width {
                let ink = grid[x, y]
                guard ink != .clear else { x += 1; continue }
                var end = x + 1
                while end < grid.width && grid[end, y] == ink { end += 1 }
                let rect = CGRect(x: origin.x + CGFloat(x) * scale, y: origin.y + CGFloat(y) * scale,
                                  width: CGFloat(end - x) * scale, height: scale)
                ctx.fill(Path(rect), with: .color(ink.color))
                x = end
            }
        }
    }
}

@MainActor
enum BlackjackArt {
    // MARK: - 카드 (13×17)

    static let cardSize = (w: 13, h: 17)

    private static let ranks: [String: [String]] = [
        "A": [".X.", "X.X", "XXX", "X.X", "X.X"], "2": ["XXX", "..X", "XXX", "X..", "XXX"],
        "3": ["XXX", "..X", ".XX", "..X", "XXX"], "4": ["X.X", "X.X", "XXX", "..X", "..X"],
        "5": ["XXX", "X..", "XXX", "..X", "XXX"], "6": ["XXX", "X..", "XXX", "X.X", "XXX"],
        "7": ["XXX", "..X", ".X.", ".X.", ".X."], "8": ["XXX", "X.X", "XXX", "X.X", "XXX"],
        "9": ["XXX", "X.X", "XXX", "..X", "XXX"], "0": ["XXX", "X.X", "X.X", "X.X", "XXX"],
        "1": [".X", "XX", ".X", ".X", ".X"], "J": ["..X", "..X", "..X", "X.X", ".X."],
        "Q": [".X.", "X.X", "X.X", "XX.", ".XX"], "K": ["X.X", "X.X", "XX.", "X.X", "X.X"],
    ]
    /// 스페이드 · 하트 · 다이아 · 클럽 (BJCard.suit 순서)
    private static let suits: [[String]] = [
        ["...X...", "..XXX..", ".XXXXX.", "XXXXXXX", "XX.X.XX", "..XXX.."],
        [".XX.XX.", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."],
        ["...X...", "..XXX..", ".XXXXX.", ".XXXXX.", "..XXX..", "...X..."],
        ["..XXX..", "..XXX..", "XX.X.XX", "XXXXXXX", "XX.X.XX", "..XXX.."],
    ]

    private static var cardCache: [Int: PixelGrid] = [:]

    /// 종이 + 검은 테두리 + 모서리 깎기 (앞면·뒷면 공통)
    private static func cardBase() -> PixelGrid {
        let w = cardSize.w, h = cardSize.h
        var g = PixelGrid(width: w, height: h, fill: .cream)
        for y in 0..<h { for x in 0..<w where x == 0 || y == 0 || x == w - 1 || y == h - 1 { g[x, y] = .outline } }
        for (x, y) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)] { g[x, y] = .clear }
        for (x, y) in [(1, 1), (w - 2, 1), (1, h - 2), (w - 2, h - 2)] { g[x, y] = .outline }
        return g
    }

    private static func cardBack() -> PixelGrid {
        let w = cardSize.w, h = cardSize.h
        var g = cardBase()
        for y in 2..<(h - 2) { for x in 2..<(w - 2) { g[x, y] = ((x + y) % 4 == 0 || (x - y + 40) % 4 == 0) ? .gold : .neon } }
        return g
    }

    private static func cardFace(label: String, suit: Int, red: Bool) -> PixelGrid {
        var g = cardBase()
        let ink: Ink = red ? .neon : .outline
        func put(_ glyph: [String], _ ox: Int, _ oy: Int) {
            for (j, row) in glyph.enumerated() { for (i, ch) in row.enumerated() where ch == "X" { g[ox + i, oy + j] = ink } }
        }
        if label == "10" { put(ranks["1"]!, 2, 2); put(ranks["0"]!, 5, 2) } else { put(ranks[label]!, 2, 2) }
        put(suits[suit], 3, 9)
        return g
    }

    /// code < 0 = 뒷면
    static func card(_ code: Int) -> PixelGrid {
        if let g = cardCache[code] { return g }
        let g: PixelGrid
        if code < 0 {
            g = cardBack()
        } else {
            let c = BJCard(code)
            g = cardFace(label: c.label, suit: c.suit, red: c.red)
        }
        cardCache[code] = g
        return g
    }

    // MARK: - 인디언 포커 카드 (숫자 1~10, 한 판에 문양 하나)

    /// `suits` 격자 번호: 스페이드 · 하트 · 다이아 · 클럽
    private static func suitIndex(_ suit: IPHand.Suit) -> Int {
        switch suit {
        case .s: 0
        case .h: 1
        case .d: 2
        case .c: 3
        }
    }

    private static var pokerCache: [String: PixelGrid] = [:]

    /// 인디언 포커 앞면: 블랙잭 카드와 같은 격자에 숫자만 1~10 (A·J·Q·K 없음)
    static func pokerCard(_ rank: Int, suit: IPHand.Suit) -> PixelGrid {
        let key = "\(rank)\(suit.rawValue)"
        if let g = pokerCache[key] { return g }
        let g = cardFace(label: "\(min(10, max(1, rank)))", suit: suitIndex(suit), red: suit == .h || suit == .d)
        pokerCache[key] = g
        return g
    }

    private static let cardBackHalf = card(-1).squeezed()
    private static let cardEdge: PixelGrid = {
        var g = PixelGrid(width: cardSize.w, height: cardSize.h)
        for y in 0..<cardSize.h { g[cardSize.w / 2, y] = .gold }
        return g
    }()

    /// 뒤집는 중 프레임 (프레임당 1/12초): 0 뒷면 → 1 뒷면 절반 → 2 골드 세로선 → 3 앞면 절반 → 4 앞면
    static func pokerFlip(_ rank: Int, suit: IPHand.Suit, stage: Int) -> PixelGrid {
        switch stage {
        case ...0: return card(-1)
        case 1: return cardBackHalf
        case 2: return cardEdge
        case 3:
            let key = "half\(rank)\(suit.rawValue)"
            if let g = pokerCache[key] { return g }
            let g = pokerCard(rank, suit: suit).squeezed()
            pokerCache[key] = g
            return g
        default: return pokerCard(rank, suit: suit)
        }
    }

    // MARK: - 칩 더미 · 금화

    /// 칩 더미 여러 개: counts[i]가 i번째 더미 높이 (블랙잭 3개씩, 포커 판돈 탑 5개씩)
    static func chipStacks(_ counts: [Int], side: Bool = false) -> PixelGrid {
        let one = [".LLLL.", "LGGGGL", "DGGGGD", ".DDDD."]
        // 사이드 팟 탑은 시안 칩
        let map: [Character: Ink] = side ? ["L": .cream, "G": .cyan, "D": .cyanBg] : ["L": .goldLight, "G": .gold, "D": .goldDark]
        let h = (counts.max() ?? 0) * 2 + 2
        var g = PixelGrid(width: counts.count * 7 - 1, height: h)
        for (s, count) in counts.enumerated() {
            for k in 0..<count { g.stamp(PixelGrid(rows: one, map: map), x: s * 7, y: h - 4 - k * 2) }
        }
        return g
    }

    static func chips(stacks: Int) -> PixelGrid {
        chipStacks(Array(repeating: 3, count: stacks))
    }

    /// 칩 n개를 한 더미 `per`개씩 쌓아 옆으로 늘린다 (n이 0 이하면 nil)
    static func chipTower(_ n: Int, per: Int, side: Bool = false) -> PixelGrid? {
        guard n > 0 else { return nil }
        var counts: [Int] = []
        var left = n
        while left > 0 { counts.append(min(per, left)); left -= per }
        return chipStacks(counts, side: side)
    }

    // MARK: - 스탬프 (BUST, BLACKJACK …)

    static func burst(rx: Int, ry: Int, fill: Ink, edge: Ink) -> PixelGrid {
        var g = PixelGrid(width: rx * 2, height: ry * 2)
        for y in 0..<g.height {
            for x in 0..<g.width {
                let nx = (Double(x) + 0.5 - Double(rx)) / Double(rx)
                let ny = (Double(y) + 0.5 - Double(ry)) / Double(ry)
                let r = (nx * nx + ny * ny).squareRoot(), a = atan2(ny, nx)
                let edgeR = 1 - 0.26 * (0.5 + 0.5 * cos(12 * a)) + 0.05 * sin(5 * a)
                if r < edgeR { g[x, y] = r > edgeR - 0.16 ? edge : fill }
            }
        }
        return g
    }

    // MARK: - 딜러 (가슴 아래부터, 154×50)

    /// 왼쪽 절반(24칸)을 계산해 좌우 대칭으로. 단추 줄부터 시작해서 얼굴·나비넥타이는 화면 밖
    private static var dealerRows: [String] {
        (0..<17).map { r in
            let arm = r < 12 ? "...kvvvk." : r == 12 ? "...kwwwk." : r < 16 ? (r == 13 ? "..kccccck" : ".kcccccck") : "..kkkkkk."
            let w = r < 4 ? 3 : r < 8 ? 2 : 1
            let strip = String((0..<w).map { i in (i == w - 1 && r % 4 == 1) ? "g" : "w" })
            let torso = "k" + String(repeating: "v", count: 14 - w)
            let left = arm + torso + strip
            return left + String(left.reversed())
        }
    }

    /// 포커 딜러: 같은 몸에 소품만 바꾼다. 소매 위 골드 밴드(5~6행), 나비넥타이, 덱 한 묶음, 칩 트레이 없음
    private static var pokerDealerRows: [String] {
        (0..<17).map { r in
            let arm = r < 12 ? (r == 5 || r == 6 ? "...kgggk." : "...kvvvk.")
                : r == 12 ? "...kwwwk." : r < 16 ? (r == 13 ? "..kccccck" : ".kcccccck") : "..kkkkkk."
            let w = r < 4 ? 3 : r < 8 ? 2 : 1
            let strip = String((0..<w).map { i in (i == w - 1 && r % 4 == 1 && r > 3) ? "g" : "w" })
            let torso = "k" + String(repeating: "v", count: 14 - w)
            let left = arm + torso + strip
            return left + String(left.reversed())
        }
    }

    private struct DealerKey: Hashable { let focus: Bool; let poker: Bool }
    private static var dealerCache: [DealerKey: PixelGrid] = [:]

    static func dealer(focus: Bool, poker: Bool = false) -> PixelGrid {
        let key = DealerKey(focus: focus, poker: poker)
        if let g = dealerCache[key] { return g }
        var g = PixelGrid(width: 154, height: 50)
        for y in 0..<17 { for x in 0..<154 { g[x, y] = .bg } }
        for x in 0..<154 { g[x, 17] = .outline; g[x, 22] = .gold }
        for y in 18..<22 { for x in 0..<154 { g[x, y] = .goldBg } }
        if !poker {
            let rack: [Ink] = [.gold, .neon, .cream, .green, .gold, .neon]
            for c in 0..<14 { for y in 18..<22 { g[49 + c * 4, y] = rack[c % rack.count]; g[50 + c * 4, y] = rack[c % rack.count] } }
        }
        for y in 23..<50 { for x in 0..<154 { g[x, y] = .felt } }
        let map: [Character: Ink] = ["k": .outline, "w": .cream, "v": .line, "g": .gold, "c": .cream]
        g.stamp(PixelGrid(rows: poker ? pokerDealerRows : dealerRows, map: map), x: 53, y: 0)
        if poker {
            for x in 6..<148 { g[x, 46] = .feltLine }
            let bow = PixelGrid(rows: ["kk.....kk", "krrk.krrk", "krrrgrrrk", "krrk.krrk", "kk.....kk"],
                                map: ["k": .outline, "r": .neon, "g": .gold])
            g.stamp(bow, x: 72, y: 0)
            // 덱: 뒷면 카드 묶음 (두 장 두께)
            let back = card(-1)
            for layer in [2, 1] { for y in 0..<17 { for x in 0..<13 where back[x, y] != .clear { g[134 + x + layer, 26 + y + layer] = .outline } } }
            g.stamp(back, x: 134, y: 26)
        } else {
            // 카드 슈
            for y in 25..<41 { for x in 132..<149 { g[x, y] = (y == 25 || y == 40 || x == 132 || x == 148) ? .outline : (y < 29 ? .neon : .line) } }
        }
        if focus { focusLines(&g) }
        dealerCache[key] = g
        return g
    }

    // MARK: - 테이블 펠트

    /// 큰 타원 테이블 하나를 좌석마다 다른 곳에서 잘라 본다 (시안 곡선 A)
    nonisolated static let rx = 300.0, ry = 160.0, rail = 7.0

    struct Seat: Hashable, Sendable {
        /// 타원 위 각도 (90 = 맨 아래, 정면)
        let phi: Double
        /// 창 안에서 레일이 지나는 점
        let ax: Int, ay: Int
        let w: Int, h: Int
    }

    struct Frame: Sendable {
        let anchor: CGPoint
        /// 테이블 안쪽(딜러 쪽) 방향
        let n: CGVector
        /// 레일을 따라 오른쪽으로
        let t: CGVector
        let p: CGPoint
    }

    nonisolated static func frame(_ s: Seat) -> Frame {
        let a = s.phi * .pi / 180
        var nx = -cos(a) / rx, ny = -sin(a) / ry
        let l = (nx * nx + ny * ny).squareRoot()
        nx /= l; ny /= l
        var tx = -ny, ty = nx
        if tx < 0 { tx = -tx; ty = -ty }
        return Frame(anchor: CGPoint(x: s.ax, y: s.ay), n: CGVector(dx: nx, dy: ny), t: CGVector(dx: tx, dy: ty),
                     p: CGPoint(x: rx * cos(a), y: ry * sin(a)))
    }

    private static func classify(_ x: Double, _ y: Double) -> Ink {
        func e(_ a: Double) -> Double { x * x / ((rx + a) * (rx + a)) + y * y / ((ry + a) * (ry + a)) }
        if e(0) < 1 { return (e(-22) >= 1 && e(-21) < 1) ? .feltLine : .felt }
        if e(1) < 1 { return .gold }
        if e(rail) < 1 { return .line }
        if e(rail + 1) < 1 { return .outline }
        return .clear
    }

    private struct FeltKey: Hashable { let seat: Seat; let focus: Bool }
    private static var feltCache: [FeltKey: PixelGrid] = [:]

    static func felt(_ s: Seat, focus: Bool) -> PixelGrid {
        let key = FeltKey(seat: s, focus: focus)
        if let g = feltCache[key] { return g }
        let f = frame(s)
        var g = PixelGrid(width: s.w, height: s.h)
        for y in 0..<s.h {
            for x in 0..<s.w {
                g[x, y] = classify(f.p.x + Double(x - s.ax) + 0.5, f.p.y + Double(y - s.ay) + 0.5)
            }
        }
        if focus { focusLines(&g) }
        feltCache[key] = g
        return g
    }

    /// 만화 집중선: 가장자리에서 안쪽으로 도트 줄
    static func focusLines(_ g: inout PixelGrid) {
        let cx = Double(g.width) / 2, cy = Double(g.height) / 2
        for k in 0..<28 {
            let ang = (Double(k) * 360 / 28 + 5) * .pi / 180
            let dx = cos(ang), dy = sin(ang)
            let tx = dx > 0 ? (Double(g.width - 1) - cx) / dx : dx < 0 ? -cx / dx : 1e9
            let ty = dy > 0 ? (Double(g.height - 1) - cy) / dy : dy < 0 ? -cy / dy : 1e9
            let t = min(tx, ty), len = [5, 9, 7][k % 3]
            for s in stride(from: 0, to: len, by: 2) {
                let px = Int((cx + dx * (t - Double(s))).rounded()), py = Int((cy + dy * (t - Double(s))).rounded())
                g[px, py] = .cream
            }
        }
    }

    /// 말풍선 꼬리 (왼쪽 아래로)
    static func tail(fill: Ink, edge: Ink = .outline) -> PixelGrid {
        PixelGrid(rows: ["kccck", ".kcck", "..kck", "...kk"], map: ["k": edge, "c": fill])
    }
}
