import Foundation
import LoungeCore
import Observation

/// 직접 입력해 저장해 둔 베팅 금액 (미니 룰렛·블랙잭). 게임마다 키가 따로고, 다시 들어와도 남아 있다.
/// 슬롯은 같은 규칙(`StakeInput`)을 `SlotMachine`이 직접 들고 있다.
@MainActor @Observable
final class SavedStake {
    private(set) var value: Int64?
    /// 편집 중인 글자. nil이면 편집창이 닫혀 있다
    var draft: String?
    var valid: Int64? { StakeInput.parse(draft) }

    private let key: String
    private let defaults: UserDefaults?

    init(key: String, defaults: UserDefaults? = .standard) {
        self.key = key
        self.defaults = defaults
        let saved = Int64(defaults?.integer(forKey: key) ?? 0)
        value = StakeInput.range.contains(saved) ? saved : nil
    }

    /// 편집창을 연다 (저장값, 없으면 지금 금액에서 시작). 열려 있으면 닫는다
    func toggle(current: Int64) {
        draft = draft == nil ? String(value ?? current) : nil
    }

    /// 입력값을 저장하고 편집창을 닫는다. 범위 밖이면 nil
    func confirm() -> Int64? {
        guard let amount = valid else { return nil }
        value = amount
        defaults?.set(Int(amount), forKey: key)
        draft = nil
        return amount
    }
}
