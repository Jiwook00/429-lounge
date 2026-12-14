import Foundation

/// 설치 명령(`LOUNGE_INVITE=코드`)이 install.sh로 남긴 "대기 중인 초대 코드".
/// 자동 수령은 하지 않고, 닉네임 입력칸(초대 코드 칸)이 이 값을 미리 채운다
public enum PendingInvite {
    public static let fileURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("429Lounge/invite-code")

    /// 파일 첫 줄을 대문자로. 영문·숫자·`-`만, 1~24자가 아니면 nil
    public static func read(from url: URL = fileURL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let code = (text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
            .trimmingCharacters(in: .whitespaces).uppercased()
        guard (1...24).contains(code.count),
              code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { return nil }
        return code
    }
}
