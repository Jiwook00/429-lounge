import Foundation

/// 직접 입력한 일반 칩 베팅 금액. 슬롯·미니 룰렛·블랙잭이 같은 범위(1~1,000칩)를 쓴다.
/// 서버 `slot_spin`·`roulette_bet`·`bj_bet`의 상한과 같은 값 — 바꾸면 마이그레이션과 docs/chip-economy.md도 같이.
public enum StakeInput {
    public static let range: ClosedRange<Int64> = 1...1_000

    /// 숫자만 있는 문자열을 범위 안의 금액으로. 공백은 앞뒤만 허용
    public static func parse(_ draft: String?) -> Int64? {
        guard let text = draft?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              text.utf8.allSatisfy({ (48...57).contains($0) }),
              let amount = Int64(text), range.contains(amount) else { return nil }
        return amount
    }
}
