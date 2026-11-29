import SwiftUI

/// 블랙잭과 인디언 포커가 같이 쓰는 만화 5컷 테이블 부품. 위 1컷 딜러 + 아래 2×2 자리 컷(U자 테이블 하나를 잘라 본 것).
/// 좌표는 테이블 영역 312×344 안의 pt. 그림은 `BlackjackArt`의 격자를 정수 배율로 찍는다.
enum CutTable {
    static let size = CGSize(width: 312, height: 344)
    static let dealerRect = CGRect(x: 0, y: 0, width: 312, height: 104)
    /// 화면 칸: 0 오른쪽 위, 1 오른쪽 아래, 2 왼쪽 아래(나), 3 왼쪽 위
    static let slotRects = [
        CGRect(x: 160, y: 112, width: 152, height: 112), CGRect(x: 160, y: 232, width: 152, height: 112),
        CGRect(x: 0, y: 232, width: 152, height: 112), CGRect(x: 0, y: 112, width: 152, height: 112),
    ]
    /// 칸마다 펠트를 자르는 타원 위 각도와 레일이 지나는 점
    static let slotArt = [
        BlackjackArt.Seat(phi: 68, ax: 37, ay: 47, w: 74, h: 54), BlackjackArt.Seat(phi: 76, ax: 37, ay: 35, w: 74, h: 54),
        BlackjackArt.Seat(phi: 90, ax: 37, ay: 35, w: 74, h: 54), BlackjackArt.Seat(phi: 112, ax: 37, ay: 47, w: 74, h: 54),
    ]
    /// 위 두 칸(0, 3)은 테이블 끝이라 레일이 기울고, 오른쪽 칸(0, 1)은 이름표가 오른쪽에 붙는다
    static func isTop(_ slot: Int) -> Bool { slot == 0 || slot == 3 }
    static func isRight(_ slot: Int) -> Bool { slot < 2 }

    /// 컷 안쪽 크기 (테두리 2pt 제외)
    static func inner(_ rect: CGRect) -> CGSize { CGSize(width: rect.width - 4, height: rect.height - 4) }
}

/// 한 컷의 펠트 위 좌표계: 레일 안쪽 방향 `n`, 레일을 따라 `t`
struct CutGeo {
    let art: BlackjackArt.Seat
    let scale: CGFloat
    let frame: BlackjackArt.Frame

    init(_ art: BlackjackArt.Seat, scale: CGFloat) {
        self.art = art
        self.scale = scale
        frame = BlackjackArt.frame(art)
    }

    func point(n: Double, t: Double = 0) -> CGPoint {
        CGPoint(x: frame.anchor.x + frame.n.dx * n + frame.t.dx * t, y: frame.anchor.y + frame.n.dy * n + frame.t.dy * t)
    }

    /// k번째 블랙잭 카드 왼쪽 위 (컷 안쪽 좌표, pt). 첫 두 장 가운데에서 레일을 따라 오른쪽으로
    func card(_ k: Int) -> CGPoint {
        let c = point(n: 17, t: (Double(k) - 0.5) * 8)
        return CGPoint(x: (c.x - 6.5).rounded() * scale, y: (c.y - 8.5).rounded() * scale)
    }

    func center(n: Double) -> CGPoint {
        let c = point(n: n)
        return CGPoint(x: (c.x * scale).rounded(), y: (c.y * scale).rounded())
    }
}

extension View {
    /// 픽셀 테두리 컷. 안쪽은 잘라서 카드가 컷 밖으로 안 나간다
    func cutPanel(border: Color, glow: Color?, rect: CGRect, shadow: Bool = false, strong: Bool = false) -> some View {
        frame(width: rect.width - 4, height: rect.height - 4, alignment: .topLeading)
            .clipped()
            .padding(2)
            .pixelBox(fill: Theme.panel, border: border)
            .background(alignment: .topLeading) {
                if shadow { Rectangle().fill(Theme.outline).offset(x: 4, y: 4) }
            }
            .modifier(OptionalGlow(color: glow, strong: strong))
            .offset(x: rect.minX, y: rect.minY)
    }

    /// 컷 사이 틈에선 안 보이게: 날아가는 것들을 컷 모양으로 마스크
    func cutMask(rects: [CGRect]) -> some View {
        mask(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(rects.enumerated()), id: \.offset) { _, rect in
                    Rectangle().frame(width: rect.width - 4, height: rect.height - 4).offset(x: rect.minX + 2, y: rect.minY + 2)
                }
            }
            .frame(width: CutTable.size.width, height: CutTable.size.height, alignment: .topLeading)
        }
    }
}

struct OptionalGlow: ViewModifier {
    let color: Color?
    var strong = false

    func body(content: Content) -> some View {
        if let color { content.glow(color, radius: strong ? 6 : 4, strong: strong) } else { content }
    }
}

/// 이름표·꼬리표
struct PixelTag: View {
    let text: String
    let color: Color
    var border: Color = Theme.line
    var fill: Color = Theme.bg
    var dashed = false

    var body: some View {
        Text(text).font(Fonts.body()).foregroundStyle(color)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(fill)
            .overlay(Rectangle().strokeBorder(border, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : [])))
            .fixedSize()
    }
}

/// 말풍선 (꼬리는 왼쪽 아래, `mirrored`면 오른쪽 아래)
struct SpeechBubble: View {
    let text: String
    let quiet: Bool
    var mirrored = false

    var body: some View {
        let fill = quiet ? Theme.creamDeep : Theme.cream
        let tail = BlackjackArt.tail(fill: quiet ? .creamDeep : .cream)
        return Text(text).font(Fonts.bold()).foregroundStyle(Theme.outline)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(fill)
            .overlay(Rectangle().strokeBorder(Theme.outline, lineWidth: 2))
            .overlay(alignment: mirrored ? .bottomTrailing : .bottomLeading) {
                GridView(grid: mirrored ? tail.mirrored() : tail, scale: 2)
                    .offset(x: mirrored ? -10 : 10, y: 6)
            }
            .fixedSize()
    }
}

/// 컷 위 금액 라벨: `+200`(초록) / `-50`(`dim`) / `±0`
struct MoneyLabel: View {
    let text: String
    let color: Color
    let dashed: Bool

    init(net: Int64, minus: String = "-", suffix: String = "", dashed: Bool = false) {
        let sign = net > 0 ? "+\(net.formatted(.number))" : net < 0 ? "\(minus)\((-net).formatted(.number))" : "±0"
        text = sign + suffix
        color = net > 0 ? Theme.green : net < 0 ? Theme.dim : Theme.muted
        self.dashed = dashed
    }

    var body: some View {
        Text(text).font(Fonts.mono()).foregroundStyle(color)
            .padding(.horizontal, 3)
            .background(Theme.outline)
            .overlay(Rectangle().strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : [])))
    }
}

/// 별 모양 스탬프 (BUST · WIN · SPLIT …)
struct BurstStamp: View {
    let rx: Int
    let ry: Int
    let fill: Ink
    let edge: Ink
    let label: String
    let text: Color
    var glowing = false

    var body: some View {
        let label = Text(label).font(Fonts.bold()).foregroundStyle(text)
        ZStack {
            GridView(grid: BlackjackArt.burst(rx: rx, ry: ry, fill: fill, edge: edge), scale: 2)
            if glowing { label.glow(Theme.gold) } else { label }
        }
    }
}

/// 아래 영역 한 줄 안내 상자
struct InfoBox: View {
    let text: String
    let color: Color
    var gold = false
    var neon = false

    var body: some View {
        Text(text).font(Fonts.body()).foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 40)
            .pixelBox(fill: gold ? Theme.goldBg : Theme.panel, border: gold ? Theme.gold : neon ? Theme.neon : Theme.line)
    }
}

/// 남은 시간 칸 (n칸 중 lit칸이 켜짐, 급하면 네온)
struct TimerCells: View {
    let lit: Int
    let total: Int
    let urgent: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<total, id: \.self) { i in
                Rectangle().fill(i < lit ? (urgent ? Theme.neon : Theme.gold) : Theme.line).frame(height: 8)
            }
        }
    }
}

/// 말풍선 팝업 (골드 테두리, 꼬리는 내 자리로)
struct PopupBubble<Content: View>: View {
    var width: CGFloat = 244
    var tailX: CGFloat = 26
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(10)
            .frame(width: width)
            .pixelBox(fill: Theme.panel, border: Theme.gold)
            .background(alignment: .topLeading) { Rectangle().fill(Theme.outline).offset(x: 4, y: 4) }
            .glow(Theme.gold)
            .overlay(alignment: .bottomLeading) {
                GridView(grid: BlackjackArt.tail(fill: .panel, edge: .gold), scale: 3).offset(x: tailX, y: 10)
            }
    }
}
