import LoungeCore
import SwiftUI

/// 직접 입력 금액 버튼 (슬롯·미니 룰렛·블랙잭 공용). 저장값이 있으면 "금액 칩 | 연필", 없으면 "직접 입력" 한 칸
struct SavedStakeButton: View {
    let value: Int64?
    let selected: Bool
    let editing: Bool
    /// 잔액이 모자라면 저장 금액 쪽만 흐려진다 (연필은 늘 누를 수 있다)
    var affordable = true
    var width: CGFloat = 100
    var height: CGFloat = 24
    let onSelect: () -> Void
    let onEdit: () -> Void

    static let pencil = PixelSprite(rows: [
        "............",
        ".........##.",
        "........####",
        ".......##.##",
        "......##.##.",
        ".....##.##..",
        "....##.##...",
        "...##.##....",
        "..#####.....",
        "..####......",
        "..###.......",
        "............",
    ], palette: ["#": Theme.gold])

    var body: some View {
        if let value {
            HStack(spacing: 0) {
                Button(action: onSelect) {
                    HStack(spacing: 3) {
                        Text(value.formatted()).font(Fonts.mono())
                        Text("칩").font(Fonts.body())
                    }
                    .foregroundStyle(selected ? Theme.bg : Theme.gold)
                    .frame(maxWidth: .infinity, minHeight: height - 4)
                    .background(selected ? Theme.gold : Theme.panel)
                }
                .accessibilityLabel("\(value.formatted())칩")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(!affordable)
                .opacity(affordable ? 1 : 0.4)
                Button(action: onEdit) {
                    PixelView(sprite: Self.pencil, scale: 1)
                        .frame(width: 28, height: height - 4)
                        .background(editing ? Theme.goldBg : Theme.panel)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Theme.gold).frame(width: 2)
                        }
                }
                .accessibilityLabel("저장 금액 수정")
                .help("저장 금액 수정")
            }
            .buttonStyle(.plain)
            .padding(2)
            .frame(width: width)
            .pixelBox(border: Theme.gold)
        } else {
            Button(action: onEdit) {
                Text("직접 입력").font(Fonts.body())
                    .frame(width: width, height: height)
                    .pixelBox(border: editing ? Theme.gold : Theme.line)
            }
            .buttonStyle(.plain)
        }
    }
}

/// 베팅 금액 입력창. 엔터·확정으로 저장, esc·취소로 닫는다. 스냅샷은 TextField를 못 그려서 글자만
/// compact: 제목 줄 없이 한 줄(높이 40, 안내 상자와 같은 크기). 범위는 입력칸 안에 적는다
struct StakeEditor: View {
    @Binding var draft: String
    var compact = false
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @Environment(\.snapshotting) private var snapshotting
    @FocusState private var focused: Bool

    private var valid: Bool { StakeInput.parse(draft) != nil }
    private var rangeText: String {
        "\(StakeInput.range.lowerBound.formatted())~\(StakeInput.range.upperBound.formatted())칩"
    }

    var body: some View {
        let invalid = !valid && !draft.isEmpty
        VStack(spacing: 5) {
            if !compact {
                HStack {
                    Text("베팅 금액").font(Fonts.bold())
                    Spacer()
                    Text(invalid ? "\(rangeText)까지 입력해요" : rangeText)
                        .font(Fonts.small())
                        .foregroundStyle(invalid ? Theme.neon : Theme.muted)
                }
            }
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    if compact {
                        Text(rangeText).font(Fonts.small())
                            .foregroundStyle(invalid ? Theme.neon : Theme.muted)
                            .fixedSize()
                    }
                    if snapshotting {
                        Text(draft).frame(maxWidth: .infinity, alignment: .trailing)
                    } else {
                        TextField("베팅 금액", text: $draft)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .onSubmit(onConfirm)
                            .onAppear { focused = true }
                    }
                    Text("칩").font(Fonts.body()).foregroundStyle(Theme.muted)
                }
                .font(Fonts.mono())
                .padding(.horizontal, 7)
                .frame(height: 26)
                .pixelBox(fill: Theme.bg, border: compact && invalid ? Theme.neon
                          : focused || snapshotting ? Theme.cyan : Theme.line)

                Button(action: onCancel) {
                    Text("취소").font(Fonts.body())
                        .frame(width: 50, height: 26)
                        .pixelBox()
                }
                Button(action: onConfirm) {
                    Text("확정").font(Fonts.bold()).foregroundStyle(Theme.bg)
                        .frame(width: 50, height: 26)
                        .pixelBox(fill: Theme.gold, border: Theme.gold)
                }
                .disabled(!valid)
                .opacity(valid ? 1 : 0.45)
            }
            .buttonStyle(.plain)
        }
        .padding(compact ? 5 : 8)
        .pixelBox(border: Theme.gold)
        .onExitCommand(perform: onCancel)
    }
}

extension Binding where Value == String? {
    /// 편집창이 열려 있을 때만 쓰는 글자 바인딩 (nil은 빈 글자로)
    var orEmpty: Binding<String> {
        Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0 })
    }
}
