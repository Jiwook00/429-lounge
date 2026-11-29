import LoungeNet
import SwiftUI

/// 라운지 카드: 앞면은 "지금 라운지" 띠, 뒷면은 "이번 주" 순위 (DESIGN.md §9, ADR-0012)
/// 뒤집기는 금화처럼 도트로: 앞면 → 반쯤 → 옆면 → 반쯤 → 뒷면 (12fps). 부드러운 3D 회전은 도트가 번져서 안 쓴다
struct LoungeCard: View {
    enum Face { case front, back }

    let crowd: LoungeCrowd
    var now: Date = .now
    /// nil = 아직 못 읽음
    var board: [BoardRow]?
    var tokenBoard: [TokenBoardRow]?
    var tokenBoardFailed = false
    var tokenBoardVisible: Bool?
    var tokenBoardSaving = false
    var initialTab: BoardCard.Tab = .games
    var onTokenBoard: () async -> Void = {}
    var onSettings: () -> Void = {}
    /// 팝오버가 닫히면 다음엔 앞면부터
    var visible = true
    /// 뒷면으로 넘길 때 (큰손 다시 읽기)
    var onBoard: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var face: Face?
    /// 뒤집는 중간 프레임. 0 = 없음, 1·3 = 반쯤, 2 = 옆면
    @State private var frame: Int?
    @State private var flipping: Task<Void, Never>?

    /// 카드 폭: 팝오버 340 - 바깥 여백 28
    private static let width: CGFloat = LoungeView.width - 28
    private static let frameTime: Duration = .milliseconds(83)

    var initialFace: Face = .front
    var initialFrame = 0
    private var currentFace: Face { face ?? initialFace }
    private var currentFrame: Int { frame ?? initialFrame }

    var body: some View {
        // 면마다 제 높이: 앞면은 띠 크기 그대로, 뒷면은 큰손 크기. 높이는 옆면 프레임(face가 바뀌는 순간)에 바뀐다
        Group {
            switch currentFace {
            case .front: PresenceStrip(crowd: crowd, now: now, onFlip: flip)
            case .back:
                BoardCard(gameRows: board, tokenRows: tokenBoard, tokenFailed: tokenBoardFailed,
                          tokenVisible: tokenBoardVisible, tokenSaving: tokenBoardSaving,
                          initialTab: initialTab, onFlip: flip, onTokenBoard: onTokenBoard, onSettings: onSettings)
            }
        }
        .hidden(currentFrame > 0)
        .overlay {
            if currentFrame > 0 { edge }
        }
        .onChange(of: visible) { _, shown in
            guard !shown else { return }
            flipping?.cancel()
            face = .front
            frame = 0
        }
    }

    /// 뒤집는 중인 카드: 반쯤은 폭 절반의 빈 카드, 옆면은 골드 세로선
    private var edge: some View {
        Group {
            if currentFrame == 2 {
                Rectangle().fill(Theme.gold).frame(width: 2)
            } else {
                Color.clear.pixelBox(border: Theme.gold).frame(width: Self.width / 2)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func flip() {
        let next: Face = currentFace == .front ? .back : .front
        if next == .back { onBoard() }
        flipping?.cancel()
        guard !reduceMotion else {
            face = next
            return
        }
        flipping = Task { @MainActor in
            for f in 1...3 {
                frame = f
                if f == 2 { face = next }
                try? await Task.sleep(for: Self.frameTime)
                if Task.isCancelled { return }
            }
            frame = 0
        }
    }
}

/// 두 순위 모두 위 10위까지, 10위 밖의 내 줄은 아래에 고정한다.
struct BoardCard: View {
    enum Tab {
        case games, tokens

        var scope: String {
            switch self {
            case .games: "주간 게임 순손익 · 월요일 초기화"
            case .tokens: "공개한 회원 기준 · 환전 집계 토큰"
            }
        }

        var explanation: String {
            switch self {
            case .games:
                "이번 주 게임에서 받은 칩에서 건 칩을 빼요.\n황금 칩은 건 칩 0으로 계산해요.\n매주 월요일 0시(한국 시간)에 새 주가 시작돼요."
            case .tokens:
                "Claude Code와 Codex에서 칩을 지급할 때 저장된 토큰을 합쳐요.\n매주 월요일 0시(한국 시간)에 새 주가 시작돼요. 각 기록은 기기의 날짜로 세어요.\n내 사용량 공개는 설정에서 끌 수 있어요."
            }
        }
    }

    let gameRows: [BoardRow]?
    let tokenRows: [TokenBoardRow]?
    let tokenFailed: Bool
    let tokenVisible: Bool?
    let tokenSaving: Bool
    let initialTab: Tab
    let onFlip: () -> Void
    let onTokenBoard: () async -> Void
    let onSettings: () -> Void

    private static let visibleLines = 5
    private static let lineHeight: CGFloat = 20

    @State private var selectedTab: Tab?
    @State private var hovered = false
    @State private var topID: String?
    @Environment(\.snapshotting) private var snapshotting
    @Environment(\.recordHelpPreview) private var previewHelp

    private var tab: Tab { selectedTab ?? initialTab }

    private var rows: [RankRow]? {
        switch tab {
        case .games: gameRows?.map { RankRow(rank: $0.rank, name: $0.name, value: $0.net, me: $0.me) }
        case .tokens: tokenRows?.map { RankRow(rank: $0.rank, name: $0.name, value: $0.tokens, me: $0.me) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onFlip) {
                HStack(spacing: 6) {
                    Rectangle().fill(Theme.gold).frame(width: 6, height: 6)
                    Text("이번 주").font(Fonts.bold())
                    Spacer()
                    Text("◂ 라운지").font(Fonts.small()).foregroundStyle(Theme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 6) {
                tabButton(.games, "테이블 성적")
                tabButton(.tokens, "토큰 사용량")
                Spacer()
                RecordHelpBadge(explanation: tab.explanation, hovered: $hovered)
            }
            .overlay(alignment: .topLeading) {
                if hovered || previewHelp {
                    RecordHelpText(explanation: tab.explanation).offset(y: 26)
                }
            }
            .zIndex(1)
            content
            Text(tab.scope).font(Fonts.small()).foregroundStyle(Theme.muted)
            if tab == .tokens, tokenVisible == false {
                HStack {
                    Text("내 사용량은 비공개예요").foregroundStyle(Theme.muted)
                    Spacer()
                    Button("설정", action: onSettings)
                        .buttonStyle(.plain)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .pixelBox(fill: Theme.panel, border: Theme.line)
                }
                .font(Fonts.small())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .pixelBox()
        .task(id: tab == .tokens && !tokenSaving) {
            guard tab == .tokens, !tokenSaving, !snapshotting else { return }
            await onTokenBoard()
        }
    }

    private func tabButton(_ target: Tab, _ label: String) -> some View {
        Button {
            guard tab != target else { return }
            selectedTab = target
            topID = nil
        } label: {
            Text(label).font(Fonts.body())
                .foregroundStyle(tab == target ? Theme.gold : Theme.muted)
                .padding(.horizontal, 8).frame(height: 24)
                .pixelBox(fill: Theme.panel, border: tab == target ? Theme.gold : Theme.line)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == target ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        if tab == .tokens, tokenFailed {
            Text("순위를 불러오지 못했어요").font(Fonts.small()).foregroundStyle(Theme.muted)
        } else if let rows {
            let top = rows.filter { $0.rank <= 10 }
            let mine = rows.first { $0.me && $0.rank > 10 }
            if top.isEmpty && mine == nil {
                Text(tab == .games ? "이번 주 첫 판은 아직이에요" : "이번 주에 공개된 사용량이 아직 없어요")
                    .font(Fonts.small()).foregroundStyle(Theme.dim)
            } else {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 4) {
                        list(top)
                        if top.count > Self.visibleLines { arrows(top) }
                    }
                    if let mine { Line(row: mine, tab: tab).frame(height: Self.lineHeight) }
                }
            }
        } else {
            Text("장부 넘기는 중…").font(Fonts.small()).foregroundStyle(Theme.dim)
        }
    }

    @ViewBuilder private func list(_ top: [RankRow]) -> some View {
        if snapshotting {
            VStack(spacing: 0) {
                ForEach(top.prefix(Self.visibleLines)) { Line(row: $0, tab: tab).frame(height: Self.lineHeight) }
            }
        } else {
            scrolling(top)
        }
    }

    private func scrolling(_ top: [RankRow]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(top) { Line(row: $0, tab: tab).frame(height: Self.lineHeight) }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $topID, anchor: .top)
        .frame(height: CGFloat(min(top.count, Self.visibleLines)) * Self.lineHeight)
    }

    /// 스크롤이 어려운 환경을 위한 화살표. 한 번에 한 줄
    private func arrows(_ top: [RankRow]) -> some View {
        let index = top.firstIndex { $0.id == topID } ?? 0
        let last = top.count - Self.visibleLines
        return VStack(spacing: 0) {
            arrow("▲", enabled: index > 0) { topID = top[max(index - 1, 0)].id }
            Spacer(minLength: 0)
            arrow("▼", enabled: index < last) { topID = top[min(index + 1, last)].id }
        }
        .frame(width: 18, height: CGFloat(Self.visibleLines) * Self.lineHeight)
    }

    private func arrow(_ glyph: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(nil) { action() }
        } label: {
            Text(glyph).font(Fonts.small())
                .foregroundStyle(enabled ? Theme.gold : Theme.dim.opacity(0.5))
                .frame(width: 18, height: Self.lineHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private struct RankRow: Identifiable {
        let rank: Int
        let name: String
        let value: Int64
        let me: Bool

        /// 닉네임은 라운지에서 하나뿐이다.
        var id: String { name }
    }

    private struct Line: View {
        let row: RankRow
        let tab: Tab

        var body: some View {
            HStack(spacing: 8) {
                Text("\(row.rank)").font(Fonts.mono()).foregroundStyle(row.rank == 1 ? Theme.gold : Theme.muted)
                    .frame(width: 14, alignment: .trailing)
                Text(row.me ? "\(row.name) (나)" : row.name).font(Fonts.body())
                    .foregroundStyle(row.rank == 1 ? Theme.gold : Theme.cream)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(tab == .games ? Self.signed(row.value) : Self.tokenAmount(row.value))
                    .font(Fonts.mono())
                    .foregroundStyle(tab == .games ? Self.color(row.value) : Theme.cream)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(Rectangle().strokeBorder(row.me ? Theme.gold : .clear, lineWidth: 2))
        }

        private static func tokenAmount(_ n: Int64) -> String {
            if n >= 1_000_000 {
                return (Double(n) / 1_000_000).formatted(.number.precision(.fractionLength(0...1))) + "M tok"
            }
            return n.formatted(.number) + " tok"
        }

        /// +4,200 / -600 / 0. 색만으로 구분하지 않게 부호를 같이 쓴다
        static func signed(_ n: Int64) -> String {
            (n > 0 ? "+" : "") + n.formatted(.number)
        }

        static func color(_ n: Int64) -> Color {
            n > 0 ? Theme.green : n < 0 ? Theme.dim : Theme.muted
        }
    }
}

private extension View {
    /// 자리는 차지하되 안 보이고 눌리지 않게
    func hidden(_ hide: Bool) -> some View {
        opacity(hide ? 0 : 1)
            .allowsHitTesting(!hide)
            .accessibilityHidden(hide)
    }
}
