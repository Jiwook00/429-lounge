import AppKit
import LoungeCore
import LoungeNet
import SwiftUI

/// 설정 안 "친구 초대": 내 코드 + 초대 문구 복사 + 받은 코드 입력
struct InviteView: View {
    let status: InviteStatus
    /// 설치 때 받아 둔 코드 (입력칸 미리 채우기)
    var prefill: String?
    var copied = false
    var onCopy: () -> Void = {}
    var redeem: (String) async -> CouponFeedback = { _ in .init(text: "") }
    var previewFeedback: CouponFeedback?

    @Environment(\.snapshotting) private var snapshotting
    @State private var code = ""
    @State private var redeeming = false
    @State private var feedback: CouponFeedback?

    private func chips(_ n: Int64) -> String { n.formatted(.number.locale(Locale(identifier: "en_US"))) }

    var body: some View {
        if !status.active && status.status == .none && status.invitedCount == 0 {
            closed
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if status.code != nil { sharePanel }
                if status.status == .none && status.active { enterPanel }
                else if status.status != .none { receivedLine }
            }
        }
    }

    private var closed: some View {
        HStack {
            Text("친구 초대").font(Fonts.bold())
            Spacer()
            Text("이벤트 종료").font(Fonts.small()).foregroundStyle(Theme.dim)
        }
        .padding(10)
        .pixelBox(fill: Theme.panel, border: Theme.line)
    }

    private var header: some View {
        HStack {
            Text("친구 초대").font(Fonts.bold())
            Spacer()
            if status.active {
                Text("둘 다 \(chips(status.inviterReward))칩").font(Fonts.small()).foregroundStyle(Theme.gold)
            } else {
                Text("이벤트 종료").font(Fonts.small()).foregroundStyle(Theme.dim)
            }
        }
    }

    // MARK: 내 코드

    private var sharePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let code = status.code {
                HStack(spacing: 8) {
                    Text(code).font(Fonts.mono()).foregroundStyle(Theme.gold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).frame(minHeight: 26)
                        .pixelBox(fill: Theme.bg, border: Theme.line)
                    if status.active { copyButton }
                }
            }
            Text(statsText).font(Fonts.small()).foregroundStyle(Theme.muted)
            if !status.active { Text("이벤트 종료 · 받은 칩은 그대로예요").font(Fonts.small()).foregroundStyle(Theme.muted) }
        }
        .padding(10)
        .pixelBox(fill: Theme.panel, border: Theme.line)
    }

    private var statsText: String {
        status.invitedCount == 0 ? "아직 아무도 안 왔어요"
            : "초대 \(status.invitedCount)명 · 받은 칩 \(chips(status.earnedReward))"
    }

    private var copyButton: some View {
        Button(action: onCopy) {
            Text(copied ? "복사됨" : "초대 문구 복사")
                .font(Fonts.bold())
                .foregroundStyle(copied ? Theme.green : Theme.bg)
                .padding(.horizontal, 10).frame(height: 26)
                .pixelBox(fill: copied ? Theme.panel : Theme.gold, border: copied ? Theme.green : Theme.gold)
        }
        .disabled(status.code == nil)
    }

    // MARK: 받은 코드

    private var enterPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("받은 초대 코드").font(Fonts.bold())
            enterRow
        }
        .padding(10)
        .pixelBox(fill: Theme.panel, border: Theme.line)
    }

    private var enterRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Group {
                    if snapshotting {
                        Text(code.isEmpty ? (prefill ?? "초대 코드") : code)
                            .foregroundStyle(code.isEmpty && prefill == nil ? Theme.muted : Theme.cream)
                    } else {
                        TextField("초대 코드", text: $code)
                            .textFieldStyle(.plain).onSubmit(submit).disabled(redeeming)
                            .onChange(of: code) { if !code.isEmpty { feedback = nil } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .pixelBox(fill: Theme.bg, border: Theme.line)
                Button(redeeming ? "확인 중" : "받기", action: submit)
                    .padding(6)
                    .pixelBox(fill: Theme.bg, border: Theme.line)
                    .disabled(redeeming || InviteText.normalize(code) == nil)
            }
            if let result = previewFeedback ?? feedback {
                Text(result.text).font(Fonts.small())
                    .foregroundStyle(result.received ? Theme.green : Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if prefill != nil && code == prefill {
                Text("설치할 때 받은 코드예요. 확인하고 받기를 눌러 주세요").font(Fonts.small()).foregroundStyle(Theme.muted)
            }
        }
        .onAppear { if code.isEmpty, let prefill { code = prefill } }
    }

    @ViewBuilder private var receivedLine: some View {
        Text(status.status == .paid
             ? "초대 코드로 \(chips(status.receivedReward))칩을 받았어요"
             : status.status == .pending ? "초대 코드를 받았어요. 닉네임을 정하면 칩이 들어와요"
             : "초대한 계정이 없어져서 칩을 못 받았어요")
            .font(Fonts.small()).foregroundStyle(status.status == .paid ? Theme.green : Theme.muted)
    }

    private func submit() {
        guard !redeeming, let submitted = InviteText.normalize(code) else { return }
        redeeming = true
        feedback = nil
        Task {
            let result = await redeem(submitted)
            if result.received { code = "" }
            feedback = result
            redeeming = false
        }
    }
}
