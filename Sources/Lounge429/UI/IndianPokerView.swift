import LoungeCore
import LoungeNet
import SwiftUI

/// 인디언 포커 (ADR-0023, DESIGN.md §인디언 포커). 로비(열린 테이블) → 대기(다음 판부터) → 테이블.
/// 내 카드는 판이 끝날 때까지 뒷면, 상대 카드만 보인다. 결과와 칩은 서버(`ip_*`)가 정하고 여기선 그리기만 한다.
struct IndianPokerView: View {
    @Bindable var table: IndianPokerTable
    /// 지갑 칩 (앉아 있으면 서버가 준 자리 칩을 먼저 쓴다)
    let chips: Int
    var onBack: () -> Void = {}
    /// 스냅샷용: 규칙 카드를 펼친 상태로
    var showHelp = false
    /// 로비·만들기 화면의 ? 설명 카드 (테이블 화면은 PokerTableScreen이 따로 가짐)
    @State private var help = false

    var body: some View {
        Group {
            if table.seated, table.leaving == nil {
                // 앉으면 블랙잭 같은 5컷 테이블 (대기·앤티·딜·베팅·결과가 한 화면)
                PokerTableScreen(table: table, chips: chips, onBack: onBack, showHelp: showHelp)
            } else {
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    VStack(spacing: 10) {
                        topBar
                        if !table.seated {
                            if table.creating {
                                createScreen
                            } else {
                                WeeklyRecordStrip(game: "indian_poker")
                                lobby
                            }
                        } else {
                            leavingScreen
                        }
                    }
                    .padding(14)
                    .frame(width: LoungeView.width)
                    .background(Theme.bg)
                    .overlay(alignment: .top) {
                        if help || showHelp {
                            PokerHelp { help = false }
                                .padding(.top, 44)
                                .padding(.horizontal, 14)
                        }
                    }
                }
            }
        }
        .foregroundStyle(Theme.cream)
    }

    // MARK: - 위 줄

    private var walletChips: Int64 { table.mySeat?.chips ?? Int64(chips) }
    private var broke: Bool { !table.seated && chips < IndianPoker.anteRange.lowerBound }

    private var topBar: some View {
        HStack(spacing: 8) {
            if table.creating && !table.seated {
                Button { table.creating = false } label: {
                    Text("‹ 로비").font(Fonts.small()).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help("열린 테이블 목록으로")
            } else {
                Button(action: onBack) {
                    Text("‹ 라운지").font(Fonts.small()).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help(table.seated ? "자리에서 일어나 라운지로 (이번 판은 폴드)" : "라운지로")
            }
            GameSoundButton()
            Spacer()
            Text("인디언 포커").font(Fonts.bold()).foregroundStyle(Theme.neon).glow(Theme.neon)
            Spacer()
            if let s = table.state, table.seated {
                pill("TABLE · \(s.members.count)/\(s.table.capacity)", color: Theme.cyan, dot: true)
            } else {
                pill(chips.formatted(.number), color: broke ? Theme.neon : Theme.gold, dot: true)
            }
            if !table.seated {
                Button { help.toggle() } label: {
                    Text("?").font(Fonts.bold()).foregroundStyle(help ? Theme.bg : Theme.gold)
                        .frame(width: 20, height: 20)
                        .pixelBox(fill: help ? Theme.gold : Theme.goldBg, border: Theme.gold)
                }
                .buttonStyle(.plain)
                .help("인디언 포커 방법")
            }
        }
    }

    private func pill(_ text: String, color: Color, dot: Bool = false, border: Color? = nil) -> some View {
        HStack(spacing: 4) {
            if dot { Rectangle().fill(color).frame(width: 6, height: 6) }
            Text(text).font(Fonts.small())
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Theme.bg)
        .overlay(Rectangle().strokeBorder(border ?? color, lineWidth: 2))
    }

    // MARK: - 나가는 중

    /// 서버가 이탈을 확인할 때까지. 실패하면 앱이 1·2·4·8초 간격으로 다시 보낸다
    private var leavingScreen: some View {
        VStack(spacing: 10) {
            notice(title: "나가는 중이에요",
                   text: "서버가 자리 정리를 확인하면 로비로 돌아가요. 연결이 끊겼으면 돌아오는 대로 다시 일어나요.",
                   color: Theme.gold)
            if table.leaveAttempts > 1 {
                Text("다시 시도 \(table.leaveAttempts - 1)번째 · 확인될 때까지 계속").font(Fonts.small()).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            note("확인되기 전에 판이 진행되면 시간이 지나 폴드될 수 있어요.")
        }
    }

    // MARK: - 로비

    @ViewBuilder
    private var lobby: some View {
        let tables = Array((table.lobby?.tables ?? []).prefix(4))
        if let reason = table.leftNotice {
            notice(title: "자리에서 빠졌어요",
                   text: reason == .noAnte ? "10초 안에 앤티를 안 내서 일어났어요"
                       : reason == .away ? "두 판 연속 시간이 지나 자동으로 일어났어요. 낸 칩은 판돈에 남았어요."
                       : "앤티 낼 칩이 모자라서 일어났어요.")
        }
        if broke {
            notice(title: "칩이 부족해요",
                   text: "앤티 \(IndianPoker.anteRange.lowerBound)칩이 있어야 앉을 수 있어요. 지금 \(chips)칩이에요. 라운지에서 오늘의 칩을 받아 오세요.")
        }
        HStack {
            Text("열린 테이블").font(Fonts.bold())
            Spacer()
            Text("카드 1~10").font(Fonts.small()).foregroundStyle(Theme.muted)
        }
        if tables.isEmpty {
            emptyLobby
        } else {
            ForEach(tables) { t in lobbyRow(t) }
        }
        if broke {
            brokeCreateBox
        } else if !tables.isEmpty {
            moreBox
        }
        if let m = table.message {
            Text(m).font(Fonts.small()).foregroundStyle(Theme.neon).frame(maxWidth: .infinity, alignment: .leading)
        }
        note("판마다 테이블 앤티를 직접 내요. 10초 안에 안 내면 자리에서 일어나요.")
    }

    private func notice(title: String, text: String, color: Color = Theme.neon) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Fonts.bold()).foregroundStyle(color)
            Text(text).font(Fonts.body()).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pixelBox(fill: Theme.panel, border: color)
    }

    private func lobbyRow(_ t: IPLobby.Table) -> some View {
        let afford = Int64(chips) >= t.ante
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(t.names.first ?? "누군가")의 테이블").font(Fonts.bold()).lineLimit(1)
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(0..<t.capacity, id: \.self) { i in
                            if i < t.humans {
                                Rectangle().fill(Theme.gold).frame(width: 8, height: 8)
                            } else {
                                Rectangle().strokeBorder(Theme.line, lineWidth: 2).frame(width: 8, height: 8)
                            }
                        }
                    }
                    Text("\(t.humans)/\(t.capacity)").font(Fonts.bold()).foregroundStyle(t.full ? Theme.muted : Theme.gold)
                    Text("앤티 \(t.ante.formatted(.number))").font(Fonts.bold()).foregroundStyle(afford ? Theme.cream : Theme.neon)
                    Text(t.handNo == nil ? "곧 시작" : "판 진행 중").font(Fonts.small())
                        .foregroundStyle(t.handNo == nil ? Theme.cyan : Theme.muted)
                }
            }
            Spacer(minLength: 0)
            let open = !t.full && afford
            Button { Task { await table.join(t.id) } } label: {
                Text(t.full ? "만석" : afford ? "입장" : "칩 부족").font(Fonts.bold())
                    .foregroundStyle(open ? Theme.bg : Theme.muted)
                    .frame(width: 64, height: 44)
                    .pixelBox(fill: open ? Theme.gold : Theme.panel, border: open ? Theme.goldDark : Theme.line)
            }
            .buttonStyle(.plain)
            .disabled(!open || table.busy)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .pixelBox()
    }

    private var emptyLobby: some View {
        VStack(spacing: 8) {
            PokerCard(face: .back)
            Text("열린 테이블이 없어요").font(Fonts.bold())
            Text("만들면 혼자여도 바로 시작해요")
                .font(Fonts.body()).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            if !broke {
                createButton("새 테이블 만들기", fill: Theme.neon, border: Theme.neonDeep).padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .overlay(Rectangle().strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 2, dash: [4, 4])))
    }

    /// 로비 아래: 자리가 없으면 새 테이블로 (만들기 화면을 연다)
    private var moreBox: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("자리가 없나요?").font(Fonts.bold()).foregroundStyle(Theme.gold)
                Text("혼자여도 바로 시작해요").font(Fonts.small()).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Button { table.creating = true } label: {
                Text("새 테이블 만들기").font(Fonts.bold()).foregroundStyle(Theme.bg)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .pixelBox(fill: Theme.gold, border: Theme.goldDark)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .pixelBox(fill: Theme.goldBg, border: Theme.gold)
    }

    private var brokeCreateBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("새 테이블 만들기").font(Fonts.bold()).foregroundStyle(Theme.muted)
            Text("칩이 부족해요 · 앤티 \(IndianPoker.anteRange.lowerBound)칩 필요").font(Fonts.bold()).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .pixelBox()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .pixelBox()
    }

    private func createButton(_ title: String, fill: Color, border: Color) -> some View {
        Button { table.creating = true } label: {
            Text(title).font(Fonts.bold()).foregroundStyle(Theme.bg)
                .frame(maxWidth: .infinity, minHeight: 44)
                .pixelBox(fill: fill, border: border)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 새 테이블 만들기

    /// 최대 인원 2·3·4(기본 4)를 고르면 자리 미리보기(나 + 봇 칸)가 바뀐다. 만들면 혼자여도 바로 시작
    private var createScreen: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                Text("새 테이블 만들기").font(Fonts.bold()).foregroundStyle(Theme.gold)
                VStack(alignment: .leading, spacing: 6) {
                    Text("최대 인원").font(Fonts.body())
                    HStack(spacing: 6) {
                        ForEach(Array(IndianPoker.seatRange), id: \.self) { n in
                            let on = table.maxSeats == n
                            Button { table.chooseSeats(n) } label: {
                                Text("\(n)명").font(Fonts.bold()).foregroundStyle(on ? Theme.gold : Theme.cream)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .pixelBox(fill: on ? Theme.goldBg : Theme.panel, border: on ? Theme.gold : Theme.line)
                            }
                            .buttonStyle(.plain)
                            .disabled(table.busy || table.joinPending)
                            .accessibilityLabel("최대 \(n)명")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("앤티").font(Fonts.body())
                    HStack(spacing: 6) {
                        ForEach(IndianPoker.antePresets, id: \.self) { n in
                            let on = table.ante == n
                            let afford = chips >= n
                            Button { table.chooseAnte(n) } label: {
                                Text("\(n)").font(Fonts.bold()).foregroundStyle(on ? Theme.gold : Theme.cream)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .pixelBox(fill: on ? Theme.goldBg : Theme.panel, border: on ? Theme.gold : Theme.line)
                            }
                            .buttonStyle(.plain)
                            .disabled(table.busy || table.joinPending || !afford)
                            .opacity(afford ? 1 : 0.4)
                            .accessibilityLabel("앤티 \(n)칩")
                        }
                    }
                    Text("판마다 \(table.ante)칩을 내요 · 최대 \(IndianPoker.anteRange.upperBound)")
                        .font(Fonts.small()).foregroundStyle(Theme.muted)
                }
                HStack(spacing: 8) {
                    ForEach(0..<table.maxSeats, id: \.self) { i in seatPreview(mine: i == 0) }
                }
                .frame(maxWidth: .infinity, minHeight: 84)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("나와 봇 \(table.maxSeats - 1)자리")
                Text("혼자여도 바로 시작해요").font(Fonts.bold()).frame(maxWidth: .infinity)
                Button { Task { await table.create() } } label: {
                    Text("만들고 앉기").font(Fonts.bold()).foregroundStyle(Theme.bg)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .pixelBox(fill: Theme.neon, border: Theme.neonDeep)
                }
                .buttonStyle(.plain)
                .disabled(table.busy || broke)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .pixelBox(fill: Theme.goldBg, border: Theme.gold)
            if let m = table.message {
                Text(m).font(Fonts.small()).foregroundStyle(Theme.neon).frame(maxWidth: .infinity, alignment: .leading)
            }
            note("판마다 앤티를 직접 내요. 10초 안에 안 내면 자리에서 일어나요.")
        }
        .onAppear { table.fitAnte(chips: Int64(chips)) }
    }

    /// 만들기 미리보기 칸 64×72: 나(골드 실선) / 봇(흐린 점선)
    private func seatPreview(mine: Bool) -> some View {
        Text(mine ? "나" : "봇")
            .font(mine ? Fonts.bold(2) : Fonts.bold())
            .foregroundStyle(mine ? Theme.gold : Theme.muted)
            .frame(width: 64, height: 72)
            .background(mine ? Theme.goldBg : Theme.bg)
            .overlay {
                if mine {
                    Rectangle().strokeBorder(Theme.gold, lineWidth: 2)
                } else {
                    Rectangle().strokeBorder(Theme.dim, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                }
            }
    }

    private func note(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            DashLine(color: Theme.line)
            Text(text).font(Fonts.small()).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 2pt 가로 점선 (안내 줄 위, 사이드 팟 구분)
private struct DashLine: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            p.move(to: CGPoint(x: 0, y: 1))
            p.addLine(to: CGPoint(x: size.width, y: 1))
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
        }
        .frame(height: 2)
    }
}
