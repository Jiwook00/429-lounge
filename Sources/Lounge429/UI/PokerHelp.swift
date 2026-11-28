import LoungeNet
import SwiftUI

/// 인디언 포커 30초 설명 (DESIGN.md §9 인디언 포커). 테이블과 같은 도트 카드로 핵심만
struct PokerHelp: View {
    var onClose: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("인디언 포커 · 30초 설명").font(Fonts.bold()).foregroundStyle(Theme.gold)
                Spacer()
                Button(action: onClose) {
                    Text("닫기").font(Fonts.small()).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            }

            row("카드 1~10 한 장. 내 카드만 나는 못 봐요") {
                HStack(spacing: 6) {
                    GridView(grid: BlackjackArt.card(-1), scale: 2)
                    GridView(grid: BlackjackArt.pokerCard(7, suit: .h), scale: 2)
                    GridView(grid: BlackjackArt.pokerCard(3, suit: .h), scale: 2)
                    Text("상대 카드를 보고 베팅해요").font(Fonts.small()).foregroundStyle(Theme.muted)
                }
            }
            row("판마다 앤티 10칩을 직접 내요") {
                Text("10초 안에 안 내면 자리에서 일어나요. 모두 내면 바로 딜.")
                    .font(Fonts.small()).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 4) {
                move("폴드", "접기. 낸 칩은 판돈에 남아요", fill: Theme.cream, border: Theme.creamDeep, text: Theme.bg)
                move("체크 · 콜", "안 걸었으면 체크, 걸었으면 맞추기", fill: Theme.neon, border: Theme.neonDeep, text: Theme.cream)
                move("베팅 · 레이즈", "더 걸기. 올인도 돼요", fill: Theme.gold, border: Theme.goldDark, text: Theme.bg)
            }
            Text("내 차례는 20초. 다 맞추면 공개, 제일 높은 숫자가 판돈을 가져가요. 동점이면 나눠요.")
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

    private func move(_ name: String, _ what: String, fill: Color, border: Color, text: Color) -> some View {
        HStack(spacing: 8) {
            Text(name).font(Fonts.bold()).foregroundStyle(text)
                .frame(width: 92, height: 22)
                .pixelBox(fill: fill, border: border)
            Text(what).font(Fonts.small())
        }
    }
}
