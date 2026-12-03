import SwiftUI

struct CouponFeedback {
    let text: String
    var received = false
}

struct CouponView: View {
    let title: String
    let linkURL: URL?
    let redeem: (String) async -> CouponFeedback
    var previewFeedback: CouponFeedback?

    @Environment(\.snapshotting) private var snapshotting
    @State private var code = ""
    @State private var redeeming = false
    @State private var feedback: CouponFeedback?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Fonts.bold())
            if let linkURL {
                Link("설문 열기 ↗", destination: linkURL)
                    .font(Fonts.small())
                    .foregroundStyle(Theme.neon)
            }
            HStack(spacing: 8) {
                Group {
                    if snapshotting {
                        Text("쿠폰 코드").foregroundStyle(Theme.muted)
                    } else {
                        TextField("쿠폰 코드", text: $code)
                            .textFieldStyle(.plain)
                            .onSubmit(submit)
                            .onChange(of: code) {
                                if !code.isEmpty { feedback = nil }
                            }
                            .disabled(redeeming)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .pixelBox(fill: Theme.bg, border: Theme.line)
                Button(redeeming ? "확인 중" : "받기", action: submit)
                    .padding(6)
                    .pixelBox(fill: Theme.bg, border: Theme.line)
                    .disabled(redeeming || trimmedCode.isEmpty)
            }
            if let result = previewFeedback ?? feedback {
                Text(result.text)
                    .font(Fonts.small())
                    .foregroundStyle(result.received ? Theme.green : Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .pixelBox(fill: Theme.panel, border: Theme.line)
    }

    private var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func submit() {
        let submitted = trimmedCode
        guard !redeeming, !submitted.isEmpty else { return }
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
