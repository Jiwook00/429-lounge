import SwiftUI

/// 슬롯 금액 선택과 저장 금액 편집.
struct SlotStakePicker: View {
    @Bindable var machine: SlotMachine
    let chips: Int
    let golden: Int
    let disabled: Bool

    private var goldenSelected: Bool { machine.useGolden && golden > 0 }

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
            if machine.stakeDraft != nil {
                StakeEditor(draft: $machine.stakeDraft.orEmpty,
                            onCancel: { machine.stakeDraft = nil },
                            onConfirm: { machine.confirmStake() })
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var customButtons: some View {
        SavedStakeButton(value: machine.customStake,
                         selected: machine.customSelected && !goldenSelected,
                         editing: machine.stakeDraft != nil,
                         onSelect: { machine.selectCustomStake() },
                         onEdit: toggleEditor)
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

    private func toggleEditor() {
        if machine.stakeDraft == nil {
            machine.openStakeEditor()
        } else {
            machine.stakeDraft = nil
        }
    }
}
