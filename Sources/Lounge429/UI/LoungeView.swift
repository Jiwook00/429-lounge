import LoungeCore
import LoungeNet
import SwiftUI

/// 메뉴바 팝오버. 스냅샷 렌더링을 위해 store 대신 값을 받는다.
struct LoungeView: View {
    let snapshot: UsageSnapshot
    let lastScan: Date?
    var chips: Int
    var golden: Int = 0
    var toast: LoungeStore.Toast?
    var online: Bool = false
    /// 지금 라운지 접속 현황 + 전광판 이벤트
    var crowd: LoungeCrowd = .empty
    /// 이번 주 큰손 (라운지 카드 뒷면, ADR-0012)
    var board: [BoardRow]?
    var tokenBoard: [TokenBoardRow]?
    var tokenBoardFailed = false
    var tokenBoardVisible: Bool?
    var tokenBoardSaving = false
    var tokenBoardVisibilityError: String?
    var onTokenBoard: () async -> Void = {}
    var onReadTokenBoardVisibility: () async -> Void = {}
    var onToggleTokenBoardVisibility: () -> Void = {}
    var onLoadCoupon: (() async -> CouponCampaign?)?
    var onRedeemCoupon: ((String, String) async -> CouponFeedback)?
    var previewCoupon: CouponCampaign?
    var previewCouponFeedback: CouponFeedback?
    var inviteStatus: InviteStatus?
    var invitePrefill: String?
    var onCopyInvite: () -> Void = {}
    var onRedeemInvite: (String) async -> CouponFeedback = { _ in .init(text: "") }
    var previewInviteFeedback: CouponFeedback?
    /// 지난주 내 순위 (칩 화면). 기록이 없으면 nil
    var lastWeekRank: Int?
    var dailyChipsAvailableAt: Date?
    var ticketLabel: (Date) -> String = { _ in "티켓 긁기 ›" }
    var ticketEnabled: (Date) -> Bool = { _ in true }
    var onTicket: () -> Void = {}
    var claimingDailyChips = false
    var onClaimDailyChips: () -> Void = {}
    /// 팝오버가 화면에 보이는지. 닫히면 라운지 카드가 앞면으로 돌아온다
    var visible = true
    /// 스냅샷용: 라운지 카드 면과 뒤집는 중간 프레임
    var cardFace: LoungeCard.Face = .front
    var cardFrame = 0
    var cardTab: BoardCard.Tab = .games
    /// 직접 정한 닉네임. 아직 안 정했으면 nil → 게임 대신 닉네임 카드
    var name: String?
    var onRename: (String) async -> String? = { _ in nil }
    /// 스냅샷용: 이름 바꾸기 카드를 펼친 상태로
    var nicknameDraft: (text: String, error: String?)?
    /// 새 버전 안내 (ADR-0010). required면 게임 대신 업데이트 카드
    var appUpdate: AppUpdate?
    var onInstallUpdate: (() -> Void)?
    /// 스냅샷용: 업데이트 카드를 펼친 상태로
    var showSettings = false
    var showUpdate = false
    var onRoulette: () -> Void = {}
    var onSlot: () -> Void = {}
    var onPlinko: () -> Void = {}
    /// 블랙잭에 앉은 회원 수 (AI 제외)
    var blackjackSeated = 0
    var onBlackjack: () -> Void = {}
    /// 인디언 포커 타일 아랫줄과 강조 (앉아 있거나 열린 테이블에 사람이 있음)
    var pokerLine = "TABLE · 비어 있음"
    var pokerHot = false
    var onPoker: () -> Void = {}
    var onBoard: () -> Void = {}
    /// 라운지 벽화 타일 아랫줄 (남은 픽셀 / 429 카운트다운)
    var wallLine: (Date) -> String = { _ in "FREE" }
    var onWall: () -> Void = {}
    /// "새로 들어온 것" 기준 버전 (스냅샷은 바꿔 넣는다). 번들 없이 돌면 "dev"라 카드·NEW 라벨이 없다
    var whatsNewVersion: String = AppInfo.version
    /// 스냅샷용: 버전별 문구, 마지막으로 본 버전, NEW 게임을 바꿔 넣는다 (nil이면 실제 값). hideWhatsNew면 카드를 감춘다
    var whatsNewNotes: [ReleaseNote] = WhatsNew.notes
    var whatsNewSeenOverride: String?
    var newGamesOverride: Set<String>?
    var hideWhatsNew = false
    /// 잭팟 시스템 알림 켬/끔
    var notify = false
    var onNotify: () -> Void = {}
    var launchAtLogin = false
    var onLaunchAtLogin: () -> Void = {}
    var onRefresh: () -> Void = {}
    var onQuit: () -> Void = {}
    /// 크리스마스 선물 상자 (시즌 중, 열 수 있을 때나 방금 열었을 때만)
    var gift: (Date) -> XmasGiftCard.State? = { _ in nil }
    var onOpenGift: () -> Void = {}

    static let width: CGFloat = 340

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    /// 크리스마스 시즌: 간판 꼬마전구·트리, 패널 뒤로 내리는 눈, 바닥에 쌓인 눈, 선물 상자
    @Environment(\.xmas) private var xmas
    @State private var renaming = false
    @State private var updating = false
    @AppStorage("viewedUpdateVersion") private var viewedUpdateVersion = ""
    @AppStorage("whatsNewSeenVersion") private var whatsNewSeenVersion = ""
    /// `NEW` 라벨을 붙일 게임들 (카드를 닫을 때 더하고, 그 게임에 들어가면 뺀다. 쉼표로 이음)
    @AppStorage("whatsNewNewGames") private var whatsNewNewGames = ""

    @State private var settingsOpen = false
    @State private var coupon: CouponCampaign?
    @State private var inviteCopied = false
    @Bindable private var audio = GameAudio.shared

    @ViewBuilder var body: some View {
        if settingsOpen || showSettings {
            VStack(alignment: .leading, spacing: 14) {
                Button("‹ 라운지") { settingsOpen = false }
                    .font(Fonts.small()).foregroundStyle(Theme.muted)
                Text("설정").font(Fonts.bold()).foregroundStyle(Theme.neon)
                settingRow("게임 소리", enabled: audio.enabled) { audio.enabled.toggle() }
                settingRow("음악·주변음", enabled: audio.backgroundEnabled) { audio.backgroundEnabled.toggle() }
                    .disabled(!audio.enabled)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("음악 음량")
                        musicVolumeSlider
                        Text(audio.musicVolume.formatted(.percent.precision(.fractionLength(0))))
                            .frame(width: 38, alignment: .trailing)
                    }
                    .font(Fonts.small())
                    Text("배경 음악").font(Fonts.small()).foregroundStyle(Theme.muted)
                    ForEach(GameAudio.Track.allCases, id: \.self) { track in
                        Button {
                            audio.track = track
                        } label: {
                            HStack {
                                Text(track.title)
                                Spacer()
                                if track == audio.track {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.green).accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 22)
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(track == audio.track ? .isSelected : [])
                    }
                }
                .padding(10)
                .pixelBox(fill: Theme.panel, border: Theme.line)
                settingRow("맥 로그인 시 자동 실행", enabled: launchAtLogin, action: onLaunchAtLogin)
                settingRow("다른 회원의 잭팟 알림", enabled: notify, action: onNotify)
                    .disabled(!online)
                if online, let name {
                    HStack {
                        Text(name)
                        Spacer()
                        Button("이름 바꾸기") { settingsOpen = false; renaming = true }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        settingRow("토큰 순위에 내 사용량 공개", enabled: tokenBoardVisible,
                                   action: onToggleTokenBoardVisibility)
                            .disabled(tokenBoardVisible == nil || tokenBoardSaving)
                        Text("켜면 닉네임과 이번 주에 이미 집계된 사용량이 다른 회원에게 보여요.")
                            .font(Fonts.small())
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let tokenBoardVisibilityError {
                            HStack {
                                Text(tokenBoardVisibilityError)
                                Spacer()
                                Button("다시 읽기") { Task { await onReadTokenBoardVisibility() } }
                            }
                            .font(Fonts.small())
                            .foregroundStyle(Theme.muted)
                        }
                    }
                    .task { await onReadTokenBoardVisibility() }
                }
                if online, let inviteStatus {
                    InviteView(status: inviteStatus, prefill: invitePrefill, copied: inviteCopied,
                               onCopy: { onCopyInvite(); inviteCopied = true }, redeem: onRedeemInvite, previewFeedback: previewInviteFeedback)
                }
                if online, let campaign = previewCoupon ?? coupon, let onRedeemCoupon {
                    CouponView(title: campaign.title, linkURL: campaign.linkURL,
                               redeem: { await onRedeemCoupon(campaign.id, $0) },
                               previewFeedback: previewCouponFeedback)
                        .id(campaign.id)
                }
            }
            .font(Fonts.body()).buttonStyle(.plain)
            .padding(14).frame(width: Self.width).background(Theme.bg).foregroundStyle(Theme.cream)
            .task(id: online && visible) {
                coupon = nil
                guard online, visible, let onLoadCoupon else { return }
                while !Task.isCancelled {
                    let active = await onLoadCoupon()
                    guard !Task.isCancelled else { return }
                    coupon = active
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        } else {
            lobby
        }
    }

    private var musicVolumeSlider: some View {
        Slider(value: $audio.musicVolume, in: 0...1, step: 0.05)
            .accessibilityLabel("배경 음악 음량")
            .frame(height: 22)
            .overlay {
                GeometryReader { geometry in
                    let travel = max(0, geometry.size.width - 16)
                    let position = travel * audio.musicVolume
                    ZStack(alignment: .leading) {
                        Theme.panel
                        Rectangle().fill(Theme.line).frame(height: 4)
                        Rectangle().fill(Theme.green).frame(width: position + 8, height: 4)
                        Rectangle().fill(Theme.cream).frame(width: 8, height: 12)
                            .offset(x: position + 4)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }

    private func settingRow(_ label: String, enabled: Bool?, action: @escaping () -> Void) -> some View {
        let value = enabled.map { $0 ? "켬" : "끔" } ?? "…"
        return Button(action: action) {
            HStack {
                Text(label)
                Spacer()
                Text(value)
                    .frame(width: 42, height: 24)
                    .pixelBox(fill: Theme.panel, border: enabled == true ? Theme.green : Theme.line)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private var lobby: some View {
        // 0.1초 틱: 네온 깜빡임과 전구 띠용. 팝오버가 열려 있을 때만 그려진다.
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let lock = snapshot.activeLock(at: context.date)
            VStack(spacing: 12) {
                header(locked: lock != nil, now: context.date)
                // 전광판: 잭팟·빅 윈 직후에만 나타난다
                if !crowd.events.isEmpty {
                    EventTicker(events: crowd.events, now: context.date, still: reduceMotion)
                }
                wallet(now: context.date)
                if online, name != nil, let state = gift(context.date) {
                    XmasGiftCard(state: state, now: context.date, onOpen: onOpenGift)
                }
                if let lock { vipBanner(lock, now: context.date) }
                if let toast { toastView(toast) }
                if let appUpdate, appUpdate.required || updating || showUpdate {
                    UpdateCard(update: appUpdate, onInstall: onInstallUpdate,
                               onClose: appUpdate.required ? nil : { updating = false })
                } else if online && (name == nil || renaming || nicknameDraft != nil) {
                    NicknameCard(
                        current: name,
                        onSave: { new in
                            let error = await onRename(new)
                            if error == nil { renaming = false }
                            return error
                        },
                        onCancel: name == nil ? nil : { renaming = false },
                        initialText: nicknameDraft?.text ?? "",
                        initialError: nicknameDraft?.error
                    )
                } else if online, let digest = pendingDigest {
                    WhatsNewCard(digest: digest,
                                 onTry: digest.game.flatMap(WhatsNew.Game.init(rawValue:)).map { game in
                                     { dismissWhatsNew(digest); open(game) }
                                 },
                                 onClose: { dismissWhatsNew(digest) })
                } else {
                    if online {
                        LoungeCard(crowd: crowd, now: context.date, board: board,
                                   tokenBoard: tokenBoard, tokenBoardFailed: tokenBoardFailed,
                                   tokenBoardVisible: tokenBoardVisible, tokenBoardSaving: tokenBoardSaving,
                                   initialTab: cardTab, onTokenBoard: onTokenBoard,
                                   onSettings: { settingsOpen = true }, visible: visible, onBoard: onBoard,
                                   initialFace: cardFace, initialFrame: cardFrame)
                            .zIndex(1)
                    }
                    games
                }
                footer
            }
            .padding(14)
            // 쌓인 눈이 바닥 줄 글자에 닿지 않게 시즌엔 아래 여백을 늘린다
            .padding(.bottom, xmas ? CGFloat(XmasSnowPile.maxHeight - 6) : 0)
            .frame(width: Self.width)
            .background {
                Theme.bg
                if xmas {
                    // 패널 뒤로 내려서 숫자·글자를 가리지 않는다
                    XmasSnowfall(time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
                }
            }
            .overlay(alignment: .bottom) { if xmas { XmasSnowPile() } }
        }
        .foregroundStyle(Theme.cream)
    }

    // MARK: - Sections

    /// 네온 간판 + 위아래 전구 띠 (DESIGN.md §10)
    private func header(locked: Bool, now: Date) -> some View {
        let t = now.timeIntervalSinceReferenceDate
        // 전구: 평소 0.5초, VIP HOUR 0.25초마다 한 칸씩 흐른다
        let chase = reduceMotion ? 0 : Int(t / (locked ? 0.25 : 0.5)) % 3
        let sign = reduceMotion ? Neon.on : Neon.sign(at: t)
        return VStack(spacing: 6) {
            bulbs(offset: chase)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 0) {
                    neonDigit("4", sign)
                    neonDigit("2", sign)
                    // 접촉 불량인 마지막 관: 간판 전체 깜빡임 + 혼자 한 번 더
                    neonDigit("9", reduceMotion ? sign : min(sign, Neon.brokenTube(at: t)))
                }
                .overlay(alignment: .topLeading) { if xmas { signLights(t, droop: 7, first: 0) } }
                Text("LOUNGE")
                    .font(Fonts.bold())
                    .foregroundStyle(Theme.cyan)
                    .glow(Theme.cyan)
                    .overlay(alignment: .topLeading) { if xmas { signLights(t, droop: 6, first: 6) } }
                if xmas {
                    PixelView(sprite: Sprites.signTree, scale: 2)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        .accessibilityHidden(true)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    // 새 버전은 읽을 때까지 발광만 숨 쉬듯 움직인다. 글자는 항상 선명하게 유지한다.
                    if let appUpdate {
                        let unread = viewedUpdateVersion != appUpdate.target.description
                        let pulse = reduceMotion ? 0.65 : 0.5 + 0.5 * sin(t * 2 * .pi / 2.8)
                        Button {
                            viewedUpdateVersion = appUpdate.target.description
                            updating.toggle()
                        } label: {
                            Text("v\(appUpdate.target.description) 나옴")
                                .font(Fonts.small())
                                .foregroundStyle(Theme.cyan)
                                .glow(Theme.cyan.opacity(unread && !appUpdate.required && !showUpdate ? 0.3 + 0.7 * pulse : 0),
                                      radius: 4, strong: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("새 버전 v\(appUpdate.target.description) 업데이트 안내")
                    } else {
                        Text(AppInfo.versionLabel)
                            .font(Fonts.small())
                            .foregroundStyle(Theme.line)
                    }
                    HStack(spacing: 4) {
                        let color = locked ? Theme.gold : Theme.green
                        Rectangle().fill(color).frame(width: 6, height: 6)
                        Text(locked ? "VIP HOUR" : "OPEN")
                            .font(Fonts.small())
                            .foregroundStyle(color)
                    }
                    .glow(locked ? Theme.gold : .clear)
                }
                // 간판 줄 정렬은 OPEN 기준 (버전 줄은 그 위로 올라간다)
                .alignmentGuide(.firstTextBaseline) { $0[.lastTextBaseline] }
            }
            .padding(.top, xmas ? 12 : 0)
            bulbs(offset: chase + 1)
        }
    }

    /// 간판 위로 처진 꼬마전구 한 자락. 글자 폭보다 양쪽 4pt 넓게, 글자 위 12pt 여백에 건다
    private func signLights(_ t: TimeInterval, droop: Int, first: Int) -> some View {
        GeometryReader { g in
            XmasLights(time: t, still: reduceMotion, droop: droop, first: first)
                .frame(width: g.size.width + 8)
                .offset(x: -4, y: -12)
        }
    }

    private func neonDigit(_ digit: String, _ level: Neon) -> some View {
        Text(digit)
            .font(Fonts.bold(2))
            .foregroundStyle(Theme.neon.opacity(level.opacity))
            .glow(level == .on ? Theme.neon : .clear, radius: 5, strong: true)
    }

    private func bulbs(offset: Int) -> some View {
        MarqueeBulbs(count: 35, offset: offset)
    }

    private func wallet(now: Date) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                PixelView(sprite: Sprites.chip, scale: 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(chips.formatted(.number))
                        .font(Fonts.mono(2))
                        .foregroundStyle(Theme.gold)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("오늘 \(snapshot.today.fresh.formatted(.number)) tok → +\((snapshot.today.fresh / 1_000).formatted(.number))칩")
                            .foregroundStyle(Theme.muted)
                        Spacer(minLength: 0)
                        if let lastWeekRank {
                            Text("지난주 \(lastWeekRank)위").fixedSize()
                                .foregroundStyle(lastWeekRank == 1 ? Theme.gold : Theme.muted)
                        }
                    }
                    .font(Fonts.small())
                }
                if golden > 0 {
                    VStack(spacing: 2) {
                        PixelView(sprite: Sprites.goldChip, scale: 2)
                        Text("×\(golden)").font(Fonts.mono()).foregroundStyle(Theme.gold)
                    }
                }
            }
            if online {
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(spacing: 0) {
                    let dailyReady = dailyChipsAvailableAt.map { $0 <= now } == true
                    Button(action: onClaimDailyChips) {
                        Text(dailyReady ? (claimingDailyChips ? "받는 중…" : "오늘의 칩 받기") : "오늘의 칩 받음")
                            .foregroundStyle(dailyReady ? Theme.gold : Theme.muted)
                            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    }.disabled(!dailyReady || claimingDailyChips)
                    Rectangle().fill(Theme.line).frame(width: 1, height: 16)
                    Button(action: onTicket) {
                        HStack(spacing: 5) {
                            if ticketEnabled(now) {
                                Image(systemName: "ticket.fill").font(.system(size: 10))
                            }
                            Text(ticketLabel(now))
                        }
                        .foregroundStyle(ticketEnabled(now) ? Theme.cream : Theme.muted)
                        .padding(.leading, 8).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    }.disabled(!ticketEnabled(now))
                }.font(Fonts.body()).buttonStyle(.plain)
            }
        }
        .padding(8)
        .pixelBox()
    }

    private func vipBanner(_ lock: RateLimitHit, now: Date) -> some View {
        HStack(spacing: 10) {
            PixelView(sprite: Sprites.goldChip, scale: 2)
            VStack(alignment: .leading, spacing: 3) {
                Text("429 Too Many Requests")
                    .font(Fonts.bold())
                    .foregroundStyle(Theme.gold)
                Text("리셋까지 \(Self.countdown(lock.resetsAt.timeIntervalSince(now))) · 황금 칩 타임")
                    .font(Fonts.small())
                Text(golden > 0 ? "황금 칩 \(golden)개 = 공짜 100칩 베팅 \(golden)번" : "황금 칩을 다 썼어요")
                    .font(Fonts.small())
                    .foregroundStyle(Theme.gold.opacity(0.8))
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .pixelBox(fill: Theme.goldBg, border: Theme.gold)
        .glow(Theme.gold, radius: 6)
    }

    private func toastView(_ t: LoungeStore.Toast) -> some View {
        Text(t.text)
            .font(Fonts.body())
            .foregroundStyle(t.golden ? Theme.bg : Theme.gold)
            .frame(maxWidth: .infinity, minHeight: 26)
            .pixelBox(fill: t.golden ? Theme.gold : Theme.goldBg, border: Theme.gold)
    }

    private var pendingDigest: ReleaseDigest? {
        guard !hideWhatsNew else { return nil }
        return ReleaseNotes.digest(whatsNewNotes, current: whatsNewVersion, seen: whatsNewSeenOverride ?? whatsNewSeenVersion)
    }

    private var newGames: Set<String> {
        newGamesOverride ?? Set(whatsNewNewGames.split(separator: ",").map(String.init))
    }

    /// 카드를 닫는다: 지금 버전까지 본 걸로 하고, 카드의 새 게임들에 `NEW`를 붙여 둔다
    private func dismissWhatsNew(_ digest: ReleaseDigest) {
        whatsNewSeenVersion = whatsNewVersion
        whatsNewNewGames = newGames.union(digest.newGames).sorted().joined(separator: ",")
    }

    /// 새로 생긴 게임이고 아직 안 들어가 봤으면 `NEW`
    private func newLabel(_ game: WhatsNew.Game) -> String? {
        newGames.contains(game.rawValue) ? "NEW" : nil
    }

    /// 타일·해보기로 게임에 들어간다. 들어가면 그 게임의 `NEW` 라벨을 뗀다
    private func open(_ game: WhatsNew.Game) {
        if newLabel(game) != nil {
            whatsNewNewGames = newGames.subtracting([game.rawValue]).sorted().joined(separator: ",")
        }
        switch game {
        case .roulette: onRoulette()
        case .slot: onSlot()
        case .plinko: onPlinko()
        case .blackjack: onBlackjack()
        case .poker: onPoker()
        case .wall: onWall()
        }
    }

    /// 게임 타일 2×3: 슬롯 · 미니 룰렛 / 블랙잭 · 인디언 포커 / 429 드롭 · 라운지 벽화
    private var games: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            Button { open(.slot) } label: {
                GameTile(sprite: xmas ? Sprites.santa : Sprites.seven, title: "슬롯", mode: "SOLO", soon: !online, live: online,
                         badge: crowd.slot > 0 ? "\(crowd.slot)명" : nil, label: newLabel(.slot))
            }
            .buttonStyle(.plain)
            .disabled(!online)
            Button { open(.roulette) } label: {
                // 홀짝 자리. 1배 크기 타일은 좁아서 인원을 아래 줄에 쓴다 (사람이 있으면 더 강하게 발광)
                GameTile(sprite: Sprites.roulette, title: "미니 룰렛",
                         mode: !online ? "TABLE" : crowd.roulette > 0 ? "TABLE · \(crowd.roulette)명 앉음" : "TABLE · 비어 있음",
                         soon: !online, live: online, hot: crowd.roulette > 0, label: newLabel(.roulette))
            }
            .buttonStyle(.plain)
            .disabled(!online)
            Button { open(.blackjack) } label: {
                // AI 빼고 앉은 회원만 센다 (빈 자리는 딜 때 AI가 채움). 4명이면 만석이라 흐리게
                GameTile(sprite: Sprites.spade, title: "블랙잭",
                         mode: !online ? "TABLE" : blackjackSeated >= 4 ? "TABLE · 4/4 만석" : "TABLE · \(blackjackSeated)/4",
                         soon: !online, live: online && blackjackSeated < 4, hot: blackjackSeated > 0 && blackjackSeated < 4,
                         label: newLabel(.blackjack))
            }
            .buttonStyle(.plain)
            .disabled(!online)
            Button { open(.poker) } label: {
                // 사람만 센다 (봇은 로비에서 숨김, ADR-0023). 소수결이 있던 자리
                GameTile(sprite: Sprites.pokerCard, title: "인디언 포커", mode: online ? pokerLine : "TABLE",
                         soon: !online, live: online, hot: online && pokerHot, label: newLabel(.poker))
            }
            .buttonStyle(.plain)
            .disabled(!online)
            Button { open(.plinko) } label: {
                GameTile(sprite: Sprites.plinko, title: "429 드롭", mode: "SOLO", soon: !online, live: online,
                         label: newLabel(.plinko))
            }
            .buttonStyle(.plain)
            .disabled(!online)
            Button { open(.wall) } label: {
                // 칩과 무관한 무료 벽 (ADR-0017). 칩 게임(네온)과 구분해 초록 + BETA 라벨
                let line = online ? wallLine(.now) : "FREE"
                GameTile(sprite: Sprites.wall, title: "라운지 벽화", mode: line,
                         soon: !online, live: online, accent: Theme.green,
                         modeColor: line.hasPrefix("429") ? Theme.neon : nil, label: newLabel(.wall) ?? "BETA")
            }
            .buttonStyle(.plain)
            .disabled(!online)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Rectangle().fill(online ? Theme.green : Theme.dim).frame(width: 6, height: 6)
            Text(online ? (name ?? "라운지 연결됨") : "오프라인")
                .foregroundStyle(online && name != nil ? Theme.cream : Theme.muted)
            Spacer()
            Button("의견") { openURL(AppInfo.feedbackURL) }.padding(.trailing, 6)
            Button("새로고침", action: onRefresh).padding(.trailing, 6)
            Button("설정") { settingsOpen = true }.padding(.trailing, 6)
            Button("종료", action: onQuit)
        }
        .font(Fonts.small())
        .foregroundStyle(Theme.muted)
        .buttonStyle(.plain)
    }

    static func countdown(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

private struct GameTile: View {
    let sprite: PixelSprite
    let title: String
    let mode: String
    var soon = true
    /// 지금 들어갈 수 있는 테이블: 네온 테두리 + 발광
    var live = false
    /// 오른쪽 위 인원 배지 (시안)
    var badge: String?
    /// 테이블에 사람이 앉아 있음: 아래 줄 강조 + 더 강한 발광
    var hot = false
    /// 아직 비공개 칸: 전부 흐리게
    var secret = false
    /// 활성 테두리·발광 색. 칩 게임은 네온, 무료 벽화는 시안
    var accent: Color = Theme.neon
    /// 아랫줄 색을 따로 정할 때 (벽화 429)
    var modeColor: Color?
    /// 이름 옆 작은 라벨 (accent 바탕)
    var label: String?

    var body: some View {
        HStack(spacing: 10) {
            PixelView(sprite: sprite, scale: 2).opacity(secret ? 0.35 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Fonts.body()).foregroundStyle(secret ? Theme.dim : Theme.cream)
                Text(mode).font(Fonts.small()).foregroundStyle(modeColor ?? (live ? accent : secret ? Theme.dim : Theme.muted))
                    .glow(hot ? accent : .clear)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .pixelBox(fill: secret ? Theme.bg : Theme.panel, border: live ? accent : Theme.line)
        .glow(live ? accent : .clear, radius: hot ? 6 : 4, strong: hot)
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) {
            if let label {
                Text(label)
                    .font(Fonts.small())
                    .foregroundStyle(Theme.bg)
                    .padding(.horizontal, 3)
                    .background(live ? accent : Theme.muted)
                    .padding(6)
            } else if let badge {
                Text(badge)
                    .font(Fonts.small())
                    .foregroundStyle(Theme.bg)
                    .padding(.horizontal, 4)
                    .background(Theme.cyan)
                    .padding(6)
            } else if soon { Text("SOON")
                .font(Fonts.small())
                .foregroundStyle(Theme.bg)
                .padding(.horizontal, 3)
                .background(Theme.muted)
                .padding(6) }
        }
    }
}
