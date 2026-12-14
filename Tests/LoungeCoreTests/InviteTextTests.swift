import Testing
@testable import LoungeCore

@Suite struct InviteTextTests {
    @Test func 초대문구에_링크_설치명령_코드가_들어간다() {
        let text = InviteText.message(code: "A1B2C3D4E5F6", reward: 10_000)
        #expect(text.contains("https://jiwook00.github.io/429-lounge/invite/?code=A1B2C3D4E5F6"))
        #expect(text.contains("curl -fsSL https://raw.githubusercontent.com/Jiwook00/429-lounge/main/scripts/install.sh | LOUNGE_INVITE=A1B2C3D4E5F6 bash"))
        #expect(text.contains("초대 코드 A1B2C3D4E5F6"))
        #expect(text.contains("10,000칩"))
    }

    @Test func 코드_정규화() {
        #expect(InviteText.normalize("  a1b2c3d4e5f6\n") == "A1B2C3D4E5F6")
        #expect(InviteText.normalize("a1b2 c3") == "A1B2C3")
        #expect(InviteText.normalize("") == nil)
    }
}
