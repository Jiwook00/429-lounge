import LoungeNet
import SwiftUI

extension EnvironmentValues {
    @Entry var weeklyRecordClient: LoungeClient? = nil
    @Entry var recordPreview: WeeklyGameRecord? = nil
    @Entry var recordHelpPreview = false
}

struct WeeklyRecordStrip: View {
    let game: String
    var holding = false
    @Environment(\.weeklyRecordClient) private var client
    @Environment(\.recordPreview) private var preview
    @Environment(\.recordHelpPreview) private var previewHelp
    @Environment(\.snapshotting) private var snapshotting
    @State private var record: WeeklyGameRecord?
    @State private var status = "기록 불러오는 중…"
    @State private var hovered = false

    private let explanation = "한 판 최고 지급액\n이긴 판에서 받은 칩을 비교해요. 동액이면 먼저 정산된 판이 올라와요.\n매주 월요일 0시(한국 시간)부터 집계해요."

    var body: some View {
        let row = snapshotting ? preview : record
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text("이번 주 최고 기록").font(Fonts.bold())
                RecordHelpBadge(explanation: explanation, hovered: $hovered)
                Spacer()
                if let row {
                    Text(bet(row)).font(Fonts.small()).foregroundStyle(Theme.muted)
                }
            }
            HStack {
                if let row {
                    Text(row.name).font(Fonts.bold()).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(row.payout.formatted())칩").font(Fonts.small(2))
                        .foregroundStyle(Theme.gold).fixedSize()
                } else {
                    Text(snapshotting ? "이번 주 첫 승리를 기다려요" : status)
                        .font(Fonts.body()).foregroundStyle(Theme.muted)
                    Spacer()
                }
            }
            .frame(height: 24)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .pixelBox(fill: Theme.panel, border: Theme.line)
        .overlay(alignment: .topLeading) {
            if hovered || previewHelp {
                RecordHelpText(explanation: explanation).offset(y: 26)
            }
        }
        .zIndex(1)
        .task(id: holding) {
            guard !holding, !snapshotting, let client else { return }
            while !Task.isCancelled {
                do {
                    let next = try await client.weeklyRecord(game: game)
                    try Task.checkCancellation()
                    record = next
                    status = "이번 주 첫 승리를 기다려요"
                } catch {
                    guard !Task.isCancelled else { return }
                    status = "기록을 불러오지 못했어요"
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func bet(_ row: WeeklyGameRecord) -> String {
        if row.golden == 0 { return "\(row.stake.formatted())칩 베팅" }
        let gold = "황금 칩 ×\(row.golden)"
        return row.stake == 0 ? gold : "\(row.stake.formatted())칩 + \(gold)"
    }
}

/// 라운지와 게임 화면에서 쓰는 호버 도움말
struct RecordHelpBadge: View {
    let explanation: String
    @Binding var hovered: Bool

    var body: some View {
        Text("?").font(Fonts.small())
            .frame(width: 20, height: 20)
            .pixelBox(fill: Theme.panel, border: Theme.line)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .accessibilityLabel(explanation)
    }
}

struct RecordHelpText: View {
    let explanation: String

    var body: some View {
        Text(explanation).font(Fonts.body()).foregroundStyle(Theme.cream)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8).pixelBox(fill: Theme.bg, border: Theme.gold)
            .allowsHitTesting(false)
    }
}
