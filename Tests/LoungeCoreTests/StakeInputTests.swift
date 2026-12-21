import Testing
@testable import LoungeCore

@Suite struct StakeInputTests {
    @Test func acceptsWholeChipsInRange() {
        #expect(StakeInput.parse("1") == 1)
        #expect(StakeInput.parse(" 750 ") == 750)
        #expect(StakeInput.parse("1000") == 1_000)
    }

    @Test func rejectsOutOfRangeOrNonDigits() {
        for bad in [nil, "", " ", "0", "1001", "-5", "+5", "1,000", "12.5", "abc", "99999999999999999999"] {
            #expect(StakeInput.parse(bad) == nil)
        }
    }
}
