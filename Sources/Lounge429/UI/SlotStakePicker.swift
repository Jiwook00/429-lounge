import SwiftUI

/// 슬롯 금액 선택과 저장 금액 편집.
struct SlotStakePicker: View {
    @Bindable var machine: SlotMachine
    let chips: Int
    let golden: Int
    let disabled: Bool

    @Environment(\.snapshotting) private var snapshotting
    @FocusState private var editingAmount: Bool

    private var goldenSelected: Bool { machine.useGolden && golden > 0 }

    private static let pencil = PixelSprite(rows: [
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
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                customButtons
                ForEach(SlotMachine.presets, id: \.self) { amount in
                    let selected = !goldenSelected && !machine.customSelected && machine.stake == amount
                    Button { machine.selectPreset(amount) } label: {
                        Text(amount.formatted()).font(Fonts.mono())
                            .foregroundStyle(selected ? Theme.bg : Theme.cream)
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .pixelBox(fill: selected ? Theme.gold : Theme.panel,
                                      border: selected ? Theme.gold : Theme.line)
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .disabled(Int64(chips) < amount)
                    .opacity(Int64(chips) < amount ? 0.4 : 1)
                }
                if golden > 0 { goldenButton }
            }
            if let draft = machine.stakeDraft { editor(draft) }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    @ViewBuilder
    private var customButtons: some View {
        if let custom = machine.customStake {
            let selected = machine.customSelected && !goldenSelected
            HStack(spacing: 0) {
                Button { machine.selectCustomStake() } label: {
                    HStack(spacing: 3) {
                        Text(custom.formatted()).font(Fonts.mono())
                        Text("칩").font(Fonts.body())
                    }
                    .foregroundStyle(selected ? Theme.bg : Theme.gold)
                    .frame(maxWidth: .infinity, minHeight: 20)
                    .background(selected ? Theme.gold : Theme.panel)
                }
                .accessibilityLabel("\(custom.formatted())칩")
                .accessibilityAddTraits(selected ? .isSelected : [])
                Button(action: toggleEditor) {
                    PixelView(sprite: Self.pencil, scale: 1)
                        .frame(width: 28, height: 20)
                        .background(machine.stakeDraft == nil ? Theme.panel : Theme.goldBg)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Theme.gold).frame(width: 2)
                        }
                }
                .accessibilityLabel("저장 금액 수정")
                .help("저장 금액 수정")
            }
            .padding(2)
            .frame(width: 100)
            .pixelBox(border: Theme.gold)
        } else {
            Button(action: toggleEditor) {
                Text("직접 입력").font(Fonts.body())
                    .frame(width: 100, height: 24)
                    .pixelBox(border: machine.stakeDraft == nil ? Theme.line : Theme.gold)
            }
        }
    }

    private var goldenButton: some View {
        Button {
            machine.stakeDraft = nil
            machine.useGolden.toggle()
        } label: {
            HStack(spacing: 3) {
                PixelView(sprite: Sprites.goldChip, scale: 1)
                Text("×\(golden.formatted())").font(Fonts.mono())
            }
            .foregroundStyle(goldenSelected ? Theme.bg : Theme.gold)
            .padding(.horizontal, 6)
            .frame(minWidth: 48, minHeight: 24)
            .pixelBox(fill: goldenSelected ? Theme.gold : Theme.goldBg, border: Theme.gold)
        }
        .accessibilityLabel("황금 칩 \(golden.formatted())개")
        .accessibilityAddTraits(goldenSelected ? .isSelected : [])
    }

    private func editor(_ draft: String) -> some View {
        let invalid = machine.validDraft == nil && !draft.isEmpty
        return VStack(spacing: 5) {
            HStack {
                Text("베팅 금액").font(Fonts.bold())
                Spacer()
                Text(invalid ? "1~1,000칩까지 입력해요" : "1~1,000칩")
                    .font(Fonts.small())
                    .foregroundStyle(invalid ? Theme.neon : Theme.muted)
            }
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    if snapshotting {
                        Text(draft).frame(maxWidth: .infinity, alignment: .trailing)
                    } else {
                        TextField("베팅 금액", text: Binding(
                            get: { machine.stakeDraft ?? "" },
                            set: { machine.stakeDraft = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .focused($editingAmount)
                        .onSubmit { machine.confirmStake() }
                        .onAppear { editingAmount = true }
                    }
                    Text("칩").font(Fonts.body()).foregroundStyle(Theme.muted)
                }
                .font(Fonts.mono())
                .padding(.horizontal, 7)
                .frame(height: 26)
                .pixelBox(fill: Theme.bg, border: editingAmount || snapshotting ? Theme.cyan : Theme.line)

                Button { machine.stakeDraft = nil } label: {
                    Text("취소").font(Fonts.body())
                        .frame(width: 50, height: 26)
                        .pixelBox()
                }
                Button {
                    machine.confirmStake()
                } label: {
                    Text("확정").font(Fonts.bold()).foregroundStyle(Theme.bg)
                        .frame(width: 50, height: 26)
                        .pixelBox(fill: Theme.gold, border: Theme.gold)
                }
                .disabled(machine.validDraft == nil)
                .opacity(machine.validDraft == nil ? 0.45 : 1)
            }
        }
        .padding(8)
        .pixelBox(border: Theme.gold)
        .onExitCommand { machine.stakeDraft = nil }
    }

    private func toggleEditor() {
        if machine.stakeDraft == nil {
            machine.openStakeEditor()
        } else {
            machine.stakeDraft = nil
        }
    }
}
