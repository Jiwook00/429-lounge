# Architecture Decision Records

[MADR](https://adr.github.io/madr/) 형식. 새 결정은 `0000-template.md`를 복사해서 다음 번호로.
이미 accepted된 문서는 고치지 않고, 바뀌면 새 ADR을 쓰고 이전 문서의 status를 `superseded by`로 바꾼다.

| #                                                   | 결정                                                                                | 상태     |
| --------------------------------------------------- | ----------------------------------------------------------------------------------- | -------- |
| [0001](0001-swift-package-menubar-app.md)           | Xcode 프로젝트 없이 Swift Package로 메뉴바 앱 구성                                  | accepted |
| [0002](0002-supabase-local-first.md)                | 백엔드는 Supabase, 개발은 로컬 Docker                                               | accepted |
| [0003](0003-server-authoritative-rpc.md)            | 게임 결과·칩은 서버 RPC에서만, 라운드는 지연 정산                                   | accepted |
| [0004](0004-chip-economy-raw-tokens.md)             | 칩은 토큰 사용량 그대로 (요금제 보정 없음)                                          | accepted |
| [0005](0005-pixel-sprites-in-code.md)               | 도트 스프라이트는 코드 격자로, 폰트는 Galmuri                                       | accepted |
| [0006](0006-anonymous-auth-file-session.md)         | 익명 로그인 + 파일 세션 저장                                                        | accepted |
| [0007](0007-remote-supabase-zip-distribution.md)    | 초대 회원 배포: 서울 Supabase + ad-hoc 서명 zip                                     | accepted |
| [0008](0008-lounge-presence.md)                     | 라운지 접속: "라운지에 있음" + "보는 중" 두 단계, Claude 상태, 서버 기록 전광판     | accepted |
| [0009](0009-codex-support-golden-per-tool.md)       | Codex 로그도 읽고 토큰은 합산, 황금 칩은 도구마다                                   | accepted |
| [0010](0010-update-notice-min-version.md)           | 업데이트: 자동 설치 대신 앱 안 안내 + 서버 최소 버전                                | accepted |
| [0011](0011-lounge-roster-offline.md)               | 라운지 명부: 접속 중이 아닌 회원도 "오프라인 · 3시간 전"으로                        | accepted |
| [0014](0014-blackjack-comic-table.md)               | 블랙잭: 만화 5컷 테이블, 좌석별 순차 턴, 빈 자리는 AI, 무한 덱 + 홀 카드 없음       | accepted |
| [0015](0015-mini-roulette-replaces-oddeven.md)      | 미니 룰렛 0~12: 0은 무효 판, 칸을 누르면 바로 걸림, 홀짝은 은퇴                     | accepted |
| [0016](0016-sparkle-updates.md)                     | Sparkle로 앱 안에서 서명된 업데이트 설치                                            | accepted |
| [0017](0017-lounge-wall-free-pixels.md)             | 라운지 벽화: 칩과 무관한 32×32 공용 벽, 칠하기는 토큰 버킷(10개, 30초 충전)         | accepted |
| [0018](0018-429-drop-plinko.md)                     | 429 드롭: 격자 플링코 + 파친코 포켓, 서버가 경로를 정하고 환수율은 DP로             | accepted |
| [0019](0019-429-drop-hot-board-vip-fever.md)        | 429 드롭 2판: 4·2·9 보드 레벨(HOT), VIP HOUR 포켓 확장, FEVER 공 40개               | accepted |
| [0022](0022-retire-minority.md)                     | 소수결 은퇴: 앱에서 빼고 서버는 새 판만 막고 기록은 보존                            | accepted |
| [0023](0023-indian-poker-server.md)                 | 인디언 포커 서버: 열린 테이블, 클라이언트 tick으로 도는 11초 타이머와 봇            | accepted |
| [0024](0024-indian-poker-ante-phase.md)             | 인디언 포커 개편: 직접 내는 앤티 단계, 딜 4초, 차례 20초, 앤티를 안 내면 일어남     | accepted |
| [0025](0025-indian-poker-table-ante.md)             | 인디언 포커 앤티를 테이블마다 정함 (프리셋 10·20·50·100, 상한 100)                  | accepted |
| [0027](0027-friend-invite.md)                       | 친구 초대: 계정당 코드 입력 한 번, 닉네임 설정 시 두 지갑에 동시 지급               | accepted |
| [0028](0028-roulette-blackjack-stake-input-1000.md) | 미니 룰렛·블랙잭도 직접 입력(1~1,000칩), 서버 상한 1,000칩, 블랙잭 이어 누르기 없앰 | accepted |
