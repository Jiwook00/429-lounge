import LoungeNet
import SwiftUI

/// 429 드롭 30초 설명. 보드와 같은 핀·칸·글자 모양으로 핵심만 (DESIGN.md 429 드롭)
struct PlinkoHelp: View {
    var onClose: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("429 드롭 · 30초 설명").font(Fonts.bold()).foregroundStyle(Theme.gold)
                Spacer()
                Button(action: onClose) {
                    Text("닫기").font(Fonts.small()).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            }

            row("DROP을 꾹 눌렀다 떼면 공이 떨어져요") {
                HStack(spacing: 6) {
                    gauge
                    Text("PERFECT에서 떼면 포켓에 잘 들어가요").font(Fonts.small()).foregroundStyle(Theme.muted)
                }
            }
            row("바깥 칸일수록 많이 받아요") {
                HStack(spacing: 2) {
                    ForEach(["16", "5", "2", "1.5", ".8", ".5", ".3"], id: \.self) { cell($0) }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                pin(Theme.gold, notch: nil, "골드", "맞으면 배수 +0.3")
                pin(Theme.cyan, notch: nil, "분열", "공이 둘로 나뉘어요")
                pin(Theme.green, notch: .outward, "범퍼", "끝 칸 쪽으로 튕겨요")
                pin(Theme.gold, notch: .inward, "깔때기", "포켓 쪽으로 모아요")
            }

            row("가운데 [429] 포켓에 들어가면 릴이 돌아요") {
                VStack(alignment: .leading, spacing: 3) {
                    reel(["429", "429", "429"], "FEVER · 공 40개", Theme.neon)
                    reel(["7", "7", "7"], "건 칩 ×5", Theme.gold)
                    reel(["BAR", "BAR", "BAR"], "건 칩 ×2", Theme.cream)
                }
            }

            row("포켓마다 한 글자. 켜질수록 핀이 늘어요") {
                HStack(spacing: 8) {
                    letters(lit: 3)
                    Text("→").font(Fonts.body()).foregroundStyle(Theme.muted)
                    letters(lit: 5)
                }
            }
            Text("다 켜지면 BONUS: 가운데 칸이 RE(한 번 더 떨어짐), FEVER도 자주. 다음 포켓까지 이어져요.")
                .font(Fonts.body())
                .fixedSize(horizontal: false, vertical: true)

            Text("공은 10~200칩, 동시에 5개까지. VIP HOUR엔 포켓이 넓어져요.")
                .font(Fonts.small()).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onClose) {
                Text("알겠어요").font(Fonts.bold()).foregroundStyle(Theme.bg)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .pixelBox(fill: Theme.gold, border: Theme.gold)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .pixelBox(fill: Theme.panel, border: Theme.gold)
        .background(alignment: .topLeading) { Rectangle().fill(Theme.outline).offset(x: 4, y: 4) }
    }

    private func row<C: View>(_ text: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(Fonts.body())
            content()
        }
    }

    /// 게이지 축소판: 가운데 PERFECT 칸만 골드
    private var gauge: some View {
        HStack(spacing: 1) {
            ForEach(0..<9, id: \.self) { i in
                Rectangle().fill(i == 6 ? Theme.gold : i < 6 ? Theme.neon : Theme.line).frame(width: 6, height: 10)
            }
        }
    }

    /// 보드 아래 배수 칸과 같은 색
    private func cell(_ label: String) -> some View {
        let color: Color = label == "16" ? Theme.neon : label == "5" ? Theme.gold
            : label == "2" || label == "1.5" ? Theme.cream : label == ".8" ? Theme.muted : Theme.dim
        return Text(label).font(Fonts.small()).foregroundStyle(color)
            .frame(width: 22, height: 18)
            .overlay(Rectangle().strokeBorder(color, lineWidth: 2))
    }

    private enum Notch { case inward, outward }

    /// 핀 2배 크기 (8×8 + 턱 4×4). 턱 방향은 보드 오른쪽 핀 기준
    private func pin(_ color: Color, notch: Notch?, _ name: String, _ what: String) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                Rectangle().fill(notch == .inward ? color : .clear).frame(width: 4, height: 4)
                Rectangle().fill(color).frame(width: 8, height: 8)
                Rectangle().fill(notch == .outward ? color : .clear).frame(width: 4, height: 4)
            }
            .frame(width: 16)
            Text(name).font(Fonts.bold()).foregroundStyle(color).frame(width: 44, alignment: .leading)
            Text(what).font(Fonts.body())
        }
    }

    private func reel(_ symbols: [String], _ what: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(Fonts.small()).foregroundStyle(color)
                        .frame(width: 26, height: 16)
                        .pixelBox(fill: Theme.outline, border: Theme.line)
                }
            }
            Text(what).font(Fonts.body()).foregroundStyle(color)
        }
    }

    /// B·O·N·U·S 글자 (켜진 글자 골드)
    private func letters(lit: Int) -> some View {
        let full = lit >= 5
        return HStack(spacing: 2) {
            ForEach(Array("BONUS".enumerated()), id: \.offset) { i, ch in
                let on = i < lit
                Text(String(ch)).font(Fonts.small())
                    .foregroundStyle(full ? Theme.bg : on ? Theme.gold : Theme.dim)
                    .frame(width: 14, height: 14)
                    .background(full ? Theme.gold : .clear)
                    .overlay(Rectangle().strokeBorder(on ? Theme.gold : Theme.line, lineWidth: 1))
            }
        }
    }
}
