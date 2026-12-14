import Foundation

/// 친구 초대: 복사하는 초대 문구와 입력 코드 정리
public enum InviteText {
    public static let guideURL = "https://jiwook00.github.io/429-lounge/invite/"
    static let installURL = "https://raw.githubusercontent.com/Jiwook00/429-lounge/main/scripts/install.sh"

    /// 메신저에 그대로 붙여넣는 문구. 안내 페이지 링크, 설치 명령, 코드를 한 번에
    public static func message(code: String, reward: Int64) -> String {
        """
        429 Lounge: Claude Code·Codex 토큰을 칩으로 바꿔 노는 메뉴바 카지노예요.
        초대 코드로 들어오면 우리 둘 다 \(reward.formatted(.number.locale(Locale(identifier: "en_US"))))칩을 받아요.

        \(guideURL)?code=\(code)

        터미널에서 바로 설치하려면
        curl -fsSL \(installURL) | LOUNGE_INVITE=\(code) bash

        초대 코드 \(code)
        """
    }

    /// 입력칸 값 정리: 공백을 없애고 대문자로. 비었으면 nil (형식 검사는 서버가 한다)
    public static func normalize(_ raw: String) -> String? {
        let code = raw.filter { !$0.isWhitespace }.uppercased()
        return code.isEmpty ? nil : code
    }
}
