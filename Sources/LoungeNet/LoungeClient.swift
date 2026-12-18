import Foundation
import Supabase

public struct LoungeConfig: Sendable {
    public var url: URL
    public var key: String

    /// `supabase start`로 띄운 로컬 스택. 키는 모든 로컬 설치에 공통인 공개 개발용 키.
    public static let local = LoungeConfig(
        url: URL(string: "http://127.0.0.1:54321")!,
        key: "sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH"
    )

    /// 운영 서버 (hi@dwook.co 조직, 서울). publishable 키라 공개돼도 된다. 쓰기는 RPC + RLS로만 열려 있다.
    public static let remote = LoungeConfig(
        url: URL(string: "https://sanozthsmcyxddnqrzkc.supabase.co")!,
        key: "sb_publishable_99CDl77tNy1QLAKJOzfi7A_1tQVjvpC"
    )

    /// 우선순위: LOUNGE_SUPABASE_URL/KEY → LOUNGE_SERVER=remote 환경변수 → Info.plist의 LoungeServer → 로컬.
    /// Finder로 띄운 .app엔 셸 환경변수가 안 넘어가서 배포 빌드는 Info.plist로 정한다.
    public static func load() -> LoungeConfig {
        let env = ProcessInfo.processInfo.environment
        if let url = env["LOUNGE_SUPABASE_URL"].flatMap(URL.init(string:)), let key = env["LOUNGE_SUPABASE_KEY"] {
            return LoungeConfig(url: url, key: key)
        }
        let server = env["LOUNGE_SERVER"] ?? Bundle.main.object(forInfoDictionaryKey: "LoungeServer") as? String
        return server == "remote" ? .remote : .local
    }
}

public enum LoungeError: LocalizedError {
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .server("betting_closed"): "베팅이 마감됐어요"
        case .server("not_named"): "이름부터 정해 주세요"
        case .server("already_bet"): "이번 판엔 이미 걸었어요"
        case .server("insufficient_chips"): "칩이 부족해요"
        case .server("invalid_amount"): "베팅 금액이 이상해요"
        case .server("no_golden"): "쓸 수 있는 황금 칩이 없어요"
        case .server("invalid_nickname"): "1~12자로 정해 주세요"
        case .server("nickname_taken"): "누가 벌써 쓰는 이름이에요"
        case .server("table_full"): "자리가 다 찼어요"
        case .server("not_your_turn"): "지금은 내 차례가 아니에요"
        case .server("cannot_double"): "지금은 더블할 수 없어요"
        case .server("not_alone"): "다른 회원도 앉아 있어요"
        case .server("not_seated"): "먼저 걸어 주세요"
        case .server("golden_outside_only"): "황금 칩은 바깥 칸에만 놓여요"
        case .server("invalid_spot"): "걸 수 없는 칸이에요"
        case .server("game_retired"): "홀짝은 문을 닫았어요 · 룰렛으로"
        case .server("invalid_pixel"): "칠할 수 없는 칸이에요"
        case .server("already_at_table"): "다른 테이블에 앉아 있어요"
        case .server("table_closed"): "닫힌 테이블이에요"
        case .server("no_table"): "없는 테이블이에요"
        case .server("invalid_bots"): "봇은 1~3명이에요"
        case .server("cannot_check"): "누가 걸어서 체크할 수 없어요"
        case .server("cannot_bet"): "이미 걸려 있어요 · 레이즈로"
        case .server("cannot_raise"): "아직 아무도 안 걸었어요 · 베팅으로"
        case .server("nothing_to_call"): "콜할 칩이 없어요"
        case .server("raise_too_small"): "직전에 올린 만큼은 올려야 해요"
        case .server("invalid_action"): "할 수 없는 행동이에요"
        case .server("stale_turn"): "이미 지나간 차례예요"
        case .server("not_started"): "카드를 나눠 주는 중이에요"
        case .server(let m): m
        }
    }

    static func wrap(_ error: any Error) -> any Error {
        if let e = error as? PostgrestError { return LoungeError.server(e.message) }
        return error
    }
}

public final class LoungeClient: Sendable {
    public let supabase: SupabaseClient

    /// profile: 세션 저장 단위. 앱은 "default", 봇은 각자 다른 이름으로 → 서로 다른 유저.
    public init(config: LoungeConfig = .load(), profile: String = "default") {
        supabase = SupabaseClient(
            supabaseURL: config.url,
            supabaseKey: config.key,
            options: .init(auth: .init(
                storage: FileAuthStorage(config: config, profile: profile),
                emitLocalSessionAsInitialSession: true
            ))
        )
    }

    public var userID: UUID? { supabase.auth.currentUser?.id }

    /// 익명 로그인(세션이 없거나 만료됐으면) + 플레이어 행 보장.
    /// 처음이면 서버가 "손님 XXXXXX"를 붙인다. name을 주면(봇) 그 이름으로 바꿔 본다.
    public func signIn(name: String? = nil) async throws -> Player {
        if (try? await supabase.auth.session) == nil {
            _ = try await supabase.auth.signInAnonymously()
        }
        var me: Player
        do {
            me = try await ensurePlayer()
        } catch {
            // 로컬 DB를 리셋하면 저장된 세션의 유저가 사라진다 → 새로 가입
            try? await supabase.auth.signOut()
            _ = try await supabase.auth.signInAnonymously()
            me = try await ensurePlayer()
        }
        if let name, me.name != name { me = try await setNickname(name) }
        return me
    }

    private func ensurePlayer() async throws -> Player {
        try await supabase.rpc("ensure_player").execute().value
    }

    /// 닉네임 정하기 / 바꾸기 (1~12자, 라운지 전체에서 하나뿐)
    public func setNickname(_ name: String) async throws -> Player {
        do {
            return try await supabase.rpc("set_nickname", params: ["p_name": name]).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    public func me() async throws -> Player? {
        guard let id = userID else { return nil }
        return try await supabase.from("players").select().eq("id", value: id).single().execute().value
    }

    public func players(_ ids: [UUID]) async throws -> [Player] {
        guard !ids.isEmpty else { return [] }
        return try await supabase.from("players").select().in("id", values: ids).execute().value
    }

    /// 서버가 요구하는 앱 최소 버전 (ADR-0010). 로그인 전에도 읽힌다
    public func minClientVersion() async throws -> String {
        struct Row: Decodable { let min_version: String }
        let row: Row = try await supabase.from("client_policy").select("min_version").single().execute().value
        return row.min_version
    }

    /// 시즌 연출 설정. 서버에 아직 열이 없거나 읽기에 실패하면 throw → 호출하는 쪽에서 기본 테마
    public func seasonPolicy() async throws -> SeasonPolicy {
        try await supabase.from("client_policy").select("season, season_ends_at").single().execute().value
    }

    /// 회원 명부: 닉네임을 정한 회원, 최근에 본 순 (ADR-0011)
    public func roster(limit: Int = 100) async throws -> [Regular] {
        try await supabase.from("players").select("id, name, last_seen_at").eq("named", value: true)
            .order("last_seen_at", ascending: false, nullsFirst: false).limit(limit).execute().value
    }

    /// 앱이 켜져 있다고 알린다 (마지막으로 본 시각, 앱 버전, 일별 접속). 서버가 1분 안의 중복은 무시한다 (ADR-0020)
    public func touchSeen(appVersion: String? = nil) async throws {
        try await supabase.rpc("touch_seen", params: ["p_app_version": appVersion]).execute()
    }

    /// 이번 주 큰손: 위 `top`명 + (그 밖이면) 내 줄 (ADR-0012)
    public func weeklyBoard(top: Int = 10) async throws -> [BoardRow] {
        try await supabase.rpc("weekly_board", params: ["p_top": top]).execute().value
    }

    public func weeklyRecord(game: String) async throws -> WeeklyGameRecord? {
        let rows: [WeeklyGameRecord] = try await supabase.rpc("weekly_game_record", params: ["p_game": game]).execute().value
        return rows.first
    }

    public func weeklyTokenBoard() async throws -> [TokenBoardRow] {
        try await supabase.rpc("weekly_token_board").execute().value
    }

    public func tokenBoardVisibility() async throws -> Bool {
        try await supabase.rpc("token_board_visibility").execute().value
    }

    public func setTokenBoardVisibility(_ visible: Bool) async throws -> Bool {
        try await supabase.rpc("token_board_visibility", params: ["p_visible": visible]).execute().value
    }

    /// 지난주 내 순위. 지난주에 안 했으면 nil (ADR-0012)
    public func lastWeekRank() async throws -> Int? {
        let rows: [LastWeekRank] = try await supabase.rpc("last_week_rank").execute().value
        return rows.first?.rank
    }

    // MARK: - 블랙잭 (ADR-0014)

    /// 밀린 단계를 진행하고 지금 판 전부를 받는다
    public func bjTick(room: String) async throws -> BJState {
        try await supabase.rpc("bj_tick", params: ["p_room": room]).execute().value
    }

    /// 자리에 앉아 건다. 판이 없으면 10초 베팅 창이 열린다
    public func bjBet(room: String, amount: Int64, golden: Bool = false) async throws -> BJState {
        struct Params: Encodable { let p_room: String; let p_amount: Int64; let p_golden: Bool }
        do {
            return try await supabase.rpc("bj_bet", params: Params(p_room: room, p_amount: amount, p_golden: golden)).execute().value
        } catch {
            throw LoungeError.wrap(error)
        }
    }

    /// 혼자 앉아 있으면 바로 딜
    public func bjDeal(room: String) async throws -> BJState {
        do {
            return try await supabase.rpc("bj_deal", params: ["p_room": room]).execute().value
        } catch {
            throw LoungeError.wrap(error)
        }
    }

    /// 내 차례: hit | stand | double
    public func bjAction(room: String, _ action: BJSeat.Action) async throws -> BJState {
        do {
            return try await supabase.rpc("bj_action", params: ["p_room": room, "p_action": action.rawValue]).execute().value
        } catch {
            throw LoungeError.wrap(error)
        }
    }

    /// 라운지 타일: 지금 판에 앉은 회원 수 (AI 제외)
    public func bjSeated(room: String) async throws -> Int {
        try await supabase.rpc("bj_seated", params: ["p_room": room]).execute().value
    }

    /// 블랙잭 테이블이 바뀌었다는 신호 (라운드·좌석). 받으면 bjTick으로 다시 읽는다.
    /// 재연결 뒤에도 한 번 보낸다 (그 사이 놓친 변경이 있을 수 있어서)
    public func bjChanges(room: String) -> AsyncStream<Void> {
        changes(channel: "bj:\(room)", tables: ["bj_rounds", "bj_seats"], room: room)
    }

    // MARK: - 인디언 포커 (ADR-0023)

    /// 열린 테이블 목록과 내가 앉은 테이블. 아무도 안 보던 테이블도 이때 따라잡아 닫힌다
    public func ipLobby() async throws -> IPLobby {
        do {
            return try await supabase.rpc("ip_lobby").execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 테이블을 만들고 앉는다 (나 + 봇 1~3명, 앤티 10~100). 첫 판이 바로 시작된다
    public func ipCreate(bots: Int, ante: Int = Int(IndianPoker.ante)) async throws -> IPState {
        do {
            return try await supabase.rpc("ip_create", params: ["p_bots": bots, "p_ante": ante]).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 열린 테이블에 앉는다. 다음 판부터 봇 자리를 차지한다
    public func ipJoin(table: Int64) async throws -> IPState {
        do {
            return try await supabase.rpc("ip_join", params: ["p_table": table]).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 일어난다. 진행 중인 판이면 폴드 (낸 칩은 판돈에 남음)
    public func ipLeave(table: Int64) async throws -> IPState {
        do {
            return try await supabase.rpc("ip_leave", params: ["p_table": table]).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 마감이 지난 일(앤티 마감, 시간 초과 폴드, 봇 행동, 다음 판)을 처리하고 테이블 전부를 받는다.
    /// 앤티 마감까지 앤티를 안 내면 자리에서 빠진다(`me.leftReason == .noAnte`)
    public func ipTick(table: Int64) async throws -> IPState {
        do {
            return try await supabase.rpc("ip_tick", params: ["p_table": table]).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 이번 판 앤티(테이블 앤티, ADR-0024·0025). hand는 보고 있는 앤티 단계 판의 `hand.id`.
    /// 안 되면 던지지 않고 `rejected`(`not_ante_phase` · `stale_hand` · `already_anted` · `insufficient_chips`)가 붙은 최신 상태
    public func ipAnte(table: Int64, hand: Int64) async throws -> IPState {
        do {
            return try await supabase.rpc("ip_ante", params: ["p_table": table, "p_hand": hand]).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 내 차례 행동. hand·turn은 보고 있는 상태의 `hand.id`·`hand.turnNo` (지난 차례로 늦게 도착하면 거절).
    /// bet·raise의 amount는 지금 베팅 위로 더 올리는 칩 (잔액보다 크면 올인).
    /// 행동이 안 되면 던지지 않고 `rejected`가 붙은 최신 상태를 돌려준다 (그 사이 정산된 시간 초과 등이 반영됨)
    public func ipAction(table: Int64, hand: Int64, turn: Int, _ action: IPSeat.Action, amount: Int64? = nil) async throws -> IPState {
        struct Params: Encodable { let p_table: Int64; let p_hand: Int64; let p_turn: Int; let p_action: String; let p_amount: Int64? }
        let params = Params(p_table: table, p_hand: hand, p_turn: turn, p_action: action.rawValue, p_amount: amount)
        do {
            return try await supabase.rpc("ip_action", params: params).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 테이블이 바뀌었다는 신호 (테이블·자리·판). 받으면 ipTick으로 다시 읽는다
    public func ipChanges(table: Int64) -> AsyncStream<Void> {
        let tables = [("ip_tables", "id"), ("ip_members", "table_id"), ("ip_hands", "table_id"), ("ip_hand_seats", "table_id")]
        return changes(channel: "ip:\(table)", tables: tables.map { ($0.0, $0.1, "\(table)") })
    }

    /// 로비 목록이 바뀌었다는 신호 (테이블이 열리고 닫힘, 사람이 앉고 일어남). 받으면 ipLobby로 다시 읽는다
    public func ipLobbyChanges() -> AsyncStream<Void> {
        changes(channel: "ip:lobby", tables: [("ip_tables", nil, nil), ("ip_members", nil, nil)])
    }

    // MARK: - 미니 룰렛 (ADR-0015)

    /// 마감이 지난 판을 정산하고 지금 판 전부를 받는다
    public func rouletteTick(room: String) async throws -> RouletteState {
        try await supabase.rpc("roulette_tick", params: ["p_room": room]).execute().value
    }

    /// 칸에 칩을 놓는다 (바로 걸림). 판이 없으면 12초 베팅 창이 열린다
    public func rouletteBet(room: String, spot: Roulette.Spot, amount: Int64, golden: Bool = false) async throws -> RouletteState {
        struct Params: Encodable { let p_room: String; let p_spot: String; let p_amount: Int64; let p_golden: Bool }
        do {
            return try await supabase.rpc("roulette_bet", params: Params(p_room: room, p_spot: spot.rawValue, p_amount: amount, p_golden: golden))
                .execute().value
        } catch {
            throw LoungeError.wrap(error)
        }
    }

    /// 혼자 걸었으면 바로 돌린다
    public func rouletteSpin(room: String) async throws -> RouletteState {
        do {
            return try await supabase.rpc("roulette_spin", params: ["p_room": room]).execute().value
        } catch {
            throw LoungeError.wrap(error)
        }
    }

    /// 룰렛 테이블이 바뀌었다는 신호 (라운드·베팅). 받으면 rouletteTick으로 다시 읽는다
    public func rouletteChanges(room: String) -> AsyncStream<Void> {
        changes(channel: "roulette:\(room)", tables: ["roulette_rounds", "roulette_bets"], room: room)
    }

    /// 테이블들의 room_code 변경을 "바뀌었다" 신호 하나로. 재연결 뒤에도 한 번 보낸다 (놓친 변경이 있을 수 있어서)
    private func changes(channel name: String, tables: [String], room: String) -> AsyncStream<Void> {
        changes(channel: name, tables: tables.map { ($0, "room_code", room) })
    }

    /// (테이블, 필터 열, 값) 변경을 "바뀌었다" 신호 하나로. 필터 열이 nil이면 테이블 전체
    private func changes(channel name: String, tables: [(String, String?, String?)]) -> AsyncStream<Void> {
        let supabase = self.supabase
        return AsyncStream { continuation in
            let task = Task {
                let channel = supabase.channel(name)
                let streams = tables.map { table, column, value in
                    if let column, let value {
                        channel.postgresChange(AnyAction.self, table: table, filter: .eq(column, value: value))
                    } else {
                        channel.postgresChange(AnyAction.self, table: table)
                    }
                }
                let statuses = channel.statusChange
                do {
                    try await channel.subscribeWithError()
                } catch {
                    continuation.finish()
                    return
                }
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { for await _ in statuses.resubscribed() { continuation.yield() } }
                    for stream in streams {
                        group.addTask { for await _ in stream { continuation.yield() } }
                    }
                }
                await supabase.removeChannel(channel)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - 라운지 벽화 (ADR-0017)

    /// 이번 주 벽과 내 버킷
    public func pixelBoard() async throws -> PixelBoardState {
        try await supabase.rpc("pixel_board").execute().value
    }

    /// 한 칸 칠하기. 버킷이 비면 에러가 아니라 status = limited
    public func pixelPaint(x: Int, y: Int, color: Int) async throws -> PixelBoardState {
        struct Params: Encodable { let p_x: Int; let p_y: Int; let p_color: Int }
        do {
            return try await supabase.rpc("pixel_paint", params: Params(p_x: x, p_y: y, p_color: color)).execute().value
        } catch {
            throw LoungeError.wrap(error)
        }
    }

    /// 벽이 바뀌었다는 신호. 재연결 뒤에도 한 번 보낸다
    public func pixelChanges() -> AsyncStream<Void> {
        let supabase = self.supabase
        return AsyncStream { continuation in
            let task = Task {
                let channel = supabase.channel("pixel_board")
                let stream = channel.postgresChange(AnyAction.self, table: "pixel_board")
                let statuses = channel.statusChange
                do {
                    try await channel.subscribeWithError()
                } catch {
                    continuation.finish()
                    return
                }
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { for await _ in statuses.resubscribed() { continuation.yield() } }
                    group.addTask { for await _ in stream { continuation.yield() } }
                }
                await supabase.removeChannel(channel)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - 칩 경제 (docs/chip-economy.md)

    public func latestTicket() async throws -> LuckyTicket? {
        let rows: [LuckyTicket] = try await supabase.from("lucky_tickets").select()
            .order("day", ascending: false).order("number", ascending: false).limit(1).execute().value
        return rows.first
    }

    public func scratchTicket(day: String, number: Int) async throws -> TicketGrant {
        struct Params: Encodable { let p_day: String; let p_number: Int }
        return try await supabase.rpc("scratch_ticket", params: Params(p_day: day, p_number: number)).execute().value
    }

    /// 오늘의 칩 수령 (+100, 누를 때 잔액 100 미만이면 +300)
    public func dailyBonus() async throws -> Grant {
        try await supabase.rpc("daily_bonus").execute().value
    }

    public func activeCouponCampaign() async throws -> CouponCampaign? {
        let campaigns: [CouponCampaign] = try await supabase.rpc("active_coupon_campaign").execute().value
        return campaigns.first
    }

    public func redeemCoupon(campaignID: String, code: String) async throws -> Grant {
        struct Params: Encodable { let p_campaign_id: String; let p_code: String }
        do {
            return try await supabase.rpc("redeem_coupon", params: Params(p_campaign_id: campaignID, p_code: code)).execute().value
        } catch {
            throw LoungeError.wrap(error)
        }
    }

    public func xmasGiftStatus() async throws -> XmasGiftStatus {
        do { return try await supabase.rpc("xmas_gift_status").execute().value } catch { throw LoungeError.wrap(error) }
    }

    public func openXmasGift() async throws -> XmasGiftOpened {
        do { return try await supabase.rpc("open_xmas_gift").execute().value } catch { throw LoungeError.wrap(error) }
    }

    public func inviteStatus() async throws -> InviteStatus {
        do { return try await supabase.rpc("invite_status").execute().value } catch { throw LoungeError.wrap(error) }
    }

    public func redeemInvite(code: String) async throws -> InviteRedemption {
        do {
            return try await supabase.rpc("redeem_invite", params: ["p_code": code]).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    /// 오늘(로컬 날짜) 누적 fresh 토큰을 보내면 아직 안 받은 만큼만 칩으로 받는다
    public func claimTokens(day: Date, fresh: Int) async throws -> Grant {
        struct Params: Encodable { let p_day: String; let p_fresh: Int }
        let d = Calendar.current.dateComponents([.year, .month, .day], from: day)
        let iso = String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
        return try await supabase.rpc("claim_tokens", params: Params(p_day: iso, p_fresh: fresh)).execute().value
    }

    /// 429 한 건당 한 번 황금 칩
    public func claimGolden(resetsAt: Date, type: String) async throws -> Grant {
        struct Params: Encodable { let p_resets_at: String; let p_type: String }
        let params = Params(p_resets_at: resetsAt.formatted(.iso8601), p_type: type)
        return try await supabase.rpc("claim_golden", params: params).execute().value
    }

    // MARK: - 슬롯

    public func spin(amount: Int64, golden: Bool = false) async throws -> SlotResult {
        struct Params: Encodable { let p_amount: Int64; let p_golden: Bool }
        do {
            return try await supabase.rpc("slot_spin", params: Params(p_amount: amount, p_golden: golden)).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    // MARK: - 429 드롭 (ADR-0018)

    /// 공 하나. lane -1|0|1, power 0~1000 (뗀 타이밍). 결과는 응답에 다 들어 있다
    public func plinkoDrop(amount: Int64, lane: Int, power: Int, golden: Bool = false) async throws -> PlinkoDrop {
        struct Params: Encodable { let p_amount: Int64; let p_lane: Int; let p_power: Int; let p_golden: Bool }
        let params = Params(p_amount: amount, p_lane: lane, p_power: power, p_golden: golden)
        do {
            return try await supabase.rpc("plinko_drop", params: params).execute().value
        } catch { throw LoungeError.wrap(error) }
    }

    // MARK: - 라운지 접속 / 전광판 (ADR-0008)

    /// 최근 `within`초 안의 전광판 이벤트 (오래된 것부터)
    public func recentEvents(within seconds: TimeInterval) async throws -> [LoungeEvent] {
        let since = Date().addingTimeInterval(-seconds).formatted(.iso8601)
        let rows: [LoungeEvent] = try await supabase.from("lounge_events").select()
            .gte("created_at", value: since).order("id", ascending: false).limit(10).execute().value
        return rows.reversed()
    }

    /// 라운지 전체 채널에 들어간다. 앱이 켜져 있는 동안 계속 붙어 있고,
    /// 맥이 잠들거나 앱을 끄면 Presence가 알아서 빠진다.
    /// 상태가 바뀌면 `LoungeLink.update`로 다시 알린다.
    public func joinLounge(as me: Member) -> LoungeLink {
        LoungeLink(supabase: supabase, me: me)
    }
}

/// 세션을 키체인 대신 파일로 저장 (ad-hoc 서명 앱의 키체인 프롬프트 회피, 봇 여러 개 분리)
struct FileAuthStorage: AuthLocalStorage {
    let dir: URL

    init(config: LoungeConfig, profile: String) {
        let host = "\(config.url.host ?? "server")-\(config.url.port ?? 443)"
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("429Lounge/sessions/\(host)/\(profile)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func file(_ key: String) -> URL {
        dir.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_"))
    }

    func store(key: String, value: Data) throws {
        try value.write(to: file(key), options: [.atomic, .completeFileProtection])
    }

    func retrieve(key: String) throws -> Data? {
        try? Data(contentsOf: file(key))
    }

    func remove(key: String) throws {
        try? FileManager.default.removeItem(at: file(key))
    }
}

/// 라운지 채널 연결. signals로 회원 목록과 전광판 이벤트를 받고, update로 내 상태를 알린다.
public final class LoungeLink: Sendable {
    public let signals: AsyncStream<LoungeSignal>
    private let channel: RealtimeChannelV2
    private let task: Task<Void, Never>
    private let latest: Latest

    /// 구독이 끝나기 전에 들어온 갱신을 잃지 않게: 마지막 상태를 들고 있다가 구독 직후 보낸다
    private actor Latest {
        var member: Member
        var subscribed = false
        init(_ m: Member) { member = m }
        func set(_ m: Member) -> Bool { member = m; return subscribed }
        func markSubscribed() -> Member { subscribed = true; return member }
        var current: Member { member }
    }

    init(supabase: SupabaseClient, me: Member) {
        let channel = supabase.channel("lounge") { $0.presence.key = me.id.uuidString }
        let latest = Latest(me)
        self.channel = channel
        self.latest = latest
        let presence = channel.presenceChange()
        let statuses = channel.statusChange
        let inserts = channel.postgresChange(InsertAction.self, table: "lounge_events")
        let (stream, continuation) = AsyncStream<LoungeSignal>.makeStream()
        signals = stream

        task = Task {
            do {
                try await channel.subscribeWithError()
                try await channel.track(await latest.markSubscribed())
            } catch {
                continuation.finish()
                return
            }
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    var members: [String: Member] = [:]
                    for await action in presence {
                        // 재연결하면 서버가 전체 목록을 다시 보낸다 → 갈아끼운다 (끊긴 사이 나간 회원이 남지 않게)
                        if action.isFullState { members = [:] }
                        // 상태 갱신은 같은 키로 "나감 + 들어옴"이 함께 온다 → 나감부터 처리
                        for key in action.leaves.keys { members[key] = nil }
                        for (key, p) in action.joins {
                            if let m = try? p.decodeState(as: Member.self) { members[key] = m }
                        }
                        continuation.yield(.members(Array(members.values)))
                    }
                }
                group.addTask {
                    // 맥이 잠들었다 깨는 등으로 소켓이 다시 연결되면 SDK는 채널에 다시 들어가기만 하고
                    // track은 다시 보내지 않는다 → 나는 남들이 보이는데 남들 화면에선 내가 사라진다
                    for await _ in statuses.resubscribed() {
                        try? await channel.track(await latest.current)
                    }
                }
                group.addTask {
                    for await action in inserts {
                        if let e = try? action.decodeRecord(as: LoungeEvent.self, decoder: AnyJSON.decoder) {
                            continuation.yield(.event(e))
                        }
                    }
                }
            }
            await supabase.removeChannel(channel)
            continuation.finish()
        }
    }

    /// 내 상태가 바뀌었을 때 (보는 중, 위치, Claude 상태, 이름)
    public func update(_ me: Member) async {
        if await latest.set(me) { try? await channel.track(me) }
    }

    public func leave() {
        task.cancel()
    }
}

extension PresenceAction {
    /// 구독(재구독) 직후 서버가 보내는 전체 목록인지. 아니면 변화분(diff)
    var isFullState: Bool { rawMessage.event == ChannelEvent.presenceState }
}

extension AsyncStream<RealtimeChannelStatus> {
    /// 처음 구독 이후 다시 구독될 때마다 (소켓 재연결 → SDK가 채널에 다시 들어감).
    /// 구독 전에 만든 스트림이어야 처음 `.subscribed`를 건너뛸 수 있다
    func resubscribed() -> AsyncFilterSequence<AsyncFilterSequence<Self>> {
        var seen = 0
        return filter { $0 == .subscribed }.filter { _ in seen += 1; return seen > 1 }
    }
}
