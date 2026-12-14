import Foundation
import Testing
@testable import LoungeCore

@Suite struct PendingInviteTests {
    private func tempFile(_ text: String?) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("invite-code")
        if let text { try text.write(to: url, atomically: true, encoding: .utf8) }
        return url
    }

    @Test func readsAndNormalizes() throws {
        #expect(PendingInvite.read(from: try tempFile("abc123\n")) == "ABC123")
        #expect(PendingInvite.read(from: try tempFile("  AB-12 \n")) == "AB-12")
    }

    @Test func emptyOrMissingOrJunkIsNil() throws {
        #expect(PendingInvite.read(from: try tempFile(nil)) == nil)
        #expect(PendingInvite.read(from: try tempFile("\n")) == nil)
        #expect(PendingInvite.read(from: try tempFile("a b; rm -rf")) == nil)
        #expect(PendingInvite.read(from: try tempFile(String(repeating: "A", count: 40))) == nil)
    }
}
