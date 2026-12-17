import Foundation
import Testing
@testable import LoungeNet

@Suite struct SeasonPolicyTests {
    let end = Date(timeIntervalSince1970: 1_798_297_200) // 2026-12-27 00:00 KST

    @Test func xmasBeforeEnd() {
        #expect(SeasonPolicy(season: "xmas", endsAt: end).xmas(at: end.addingTimeInterval(-1)))
    }

    @Test func offAtAndAfterEnd() {
        let policy = SeasonPolicy(season: "xmas", endsAt: end)
        #expect(!policy.xmas(at: end))
        #expect(!policy.xmas(at: end.addingTimeInterval(60)))
    }

    @Test func offWithoutSeasonOrEnd() {
        #expect(!SeasonPolicy(season: nil, endsAt: end).xmas(at: end.addingTimeInterval(-60)))
        #expect(!SeasonPolicy(season: "xmas", endsAt: nil).xmas(at: end.addingTimeInterval(-60)))
        #expect(!SeasonPolicy(season: "halloween", endsAt: end).xmas(at: end.addingTimeInterval(-60)))
    }

    @Test func decodesGiftStatus() throws {
        let closed = try JSONDecoder().decode(XmasGiftStatus.self, from: Data(#"{"available":true,"opened":false,"amount":null}"#.utf8))
        #expect(closed == XmasGiftStatus(available: true, opened: false, amount: nil))
        let opened = try JSONDecoder().decode(XmasGiftOpened.self, from: Data(#"{"amount":12240,"chips":47152}"#.utf8))
        #expect(opened == XmasGiftOpened(amount: 12_240, chips: 47_152))
    }
}
