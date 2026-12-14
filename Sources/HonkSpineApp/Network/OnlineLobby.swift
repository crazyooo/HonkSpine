import Foundation
import HonkSpineCore
import Observation

/// Edited in the sheet as a draft. Typing into the server field must never
/// redirect a timer heartbeat, even if the user pauses mid-address.
struct LobbySettings: Equatable {
    var address: String
    var nickname: String
    var shareGlobal: Bool

    var origin: HonkOrigin? { HonkOrigin(address) }
    var cleanName: String { String(nickname.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)) }
}

@Observable
final class OnlineLobby {
    private let defaults: UserDefaults
    private let service: OnlineSyncService
    private let legacyID: String
    private let accountScope: AccountScope
    private let sample: (ScoreDay) -> (GameSnapshot, String)?
    private let onPoke: (String) -> Void
    private let onCopy: (String) -> Bool
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    private(set) var settings: LobbySettings
    private(set) var enabled: Bool
    private(set) var busy = false
    private(set) var status = ""
    private(set) var error = ""
    private(set) var feedback = ""
    private(set) var entries: [OnlineBoardEntry] = [] {
        didSet { if entries.isEmpty { playerCount = 0; finishers = 0 } }
    }
    private(set) var playerCount = 0
    private(set) var finishers = 0
    private(set) var scope = "global"
    private(set) var period = "today"
    private(set) var code = ""
    var input = ""

    var playerID: String { settings.origin?.playerID(legacyID, preserving: accountScope.owner) ?? "" }
    var currentRoom: RoomInvitation? {
        guard let origin = settings.origin else { return nil }
        return RoomInvitation(code: code, origin: origin)
    }
    var invitation: RoomInvitation? {
        guard let origin = settings.origin else { return nil }
        return RoomInvitation(pasted: input, current: origin)
    }

    init(legacyID: String, defaults: UserDefaults = .standard, service: OnlineSyncService? = nil,
         sample: @escaping (ScoreDay) -> (GameSnapshot, String)?, onPoke: @escaping (String) -> Void,
         onCopy: @escaping (String) -> Bool) {
        self.legacyID = legacyID
        self.defaults = defaults
        let identity = AccountScope(defaults: defaults)
        self.accountScope = identity
        self.service = service ?? OnlineSyncService(credential: identity.load)
        self.sample = sample
        self.onPoke = onPoke
        self.onCopy = onCopy
        let raw = defaults.string(forKey: "onlineServerURL") ?? HonkOrigin.official.value
        let origin = HonkOrigin(raw)
        let active = defaults.bool(forKey: "onlineEnabled") && origin != nil
        let nickname = defaults.string(forKey: "onlineNickname") ?? "工位小鹅\(Int.random(in: 1000...9999))"
        settings = LobbySettings(address: origin?.value ?? raw, nickname: nickname,
                                 shareGlobal: defaults.object(forKey: "onlineShareGlobal") as? Bool ?? active)
        enabled = active
        if let origin {
            let previous = defaults.string(forKey: "onlineRoomCode")
            let rooms = defaults.dictionary(forKey: "roomsByOrigin")
            let stored = rooms?[origin.value] as? String ?? (rooms == nil ? previous : nil) ?? ""
            if let room = RoomInvitation(code: stored, origin: origin) {
                code = room.code
                scope = "room"
            }
        }
    }

    func prefill(_ url: URL) {
        error = ""
        feedback = ""
        guard let invite = RoomInvitation(deepLink: url) else {
            input = ""
            error = "邀请链接无法识别，请向朋友核对口令。"
            return
        }
        input = invite.link
    }

    func configure(_ draft: LobbySettings) {
        guard !busy else { return }
        guard let origin = draft.origin else {
            error = "请填写 HTTPS 网站首页地址，本机调试可用 localhost 或 127.0.0.1。"
            return
        }
        guard !draft.cleanName.isEmpty else { error = "请先取个昵称。"; return }
        if origin != settings.origin {
            // Never send a previous host's room code to the new server.
            saveRoom()
            let stored = defaults.dictionary(forKey: "roomsByOrigin")?[origin.value] as? String ?? ""
            code = RoomInvitation(code: stored, origin: origin)?.code ?? ""
        }
        activate(LobbySettings(address: origin.value, nickname: draft.cleanName, shareGlobal: draft.shareGlobal))
        sync()
    }

    private func activate(_ saved: LobbySettings) {
        settings = saved
        defaults.set(settings.address, forKey: "onlineServerURL")
        defaults.set(settings.nickname, forKey: "onlineNickname")
        defaults.set(settings.shareGlobal, forKey: "onlineShareGlobal")
        enabled = true
        defaults.set(true, forKey: "onlineEnabled")
        entries = []
        feedback = ""
        scope = code.isEmpty && settings.shareGlobal ? "global" : "room"
        period = "today"
    }

    func disconnect() {
        activeTask?.cancel()
        activeTask = nil
        busy = false
        enabled = false
        defaults.set(false, forKey: "onlineEnabled")
        entries = []
        status = ""
        error = ""
        feedback = "已暂停同步，服务端已有的记录会保留。"
    }

    private func saveRoom() {
        guard let origin = settings.origin else { return }
        var rooms = defaults.dictionary(forKey: "roomsByOrigin") as? [String: String] ?? [:]
        rooms[origin.value] = code
        defaults.set(rooms, forKey: "roomsByOrigin")
    }

    func copyInvitation(codeOnly: Bool = false) {
        guard let room = currentRoom else { return }
        let copied = onCopy(codeOnly ? room.code : room.message)
        feedback = copied ? (codeOnly ? "房码已复制。" : "已复制邀请和链接，粘贴到聊天里就能发给朋友。") : "复制失败，请重试。"
    }

    func changeBoard(scope: String, period: String) {
        if self.scope != scope || self.period != period { entries = [] }
        self.scope = scope
        self.period = period
        refresh()
    }

    func refresh() { run(.board) }
    func sync() { run(.heartbeat) }
    func leave() { if !code.isEmpty { run(.leave) } }
    // The user explicitly approves the displayed profile here. Activation is
    // committed only after the chosen server accepts the join/create request.
    func enterRoom(draft: LobbySettings, create: Bool) {
        guard let origin = settings.origin, draft.origin == origin, !draft.cleanName.isEmpty else {
            error = "请先保存正确的服务器地址和昵称。"
            return
        }
        let profile = LobbySettings(address: origin.value, nickname: draft.cleanName, shareGlobal: draft.shareGlobal)
        if create {
            guard code.isEmpty else { return }
            run(.create, activating: profile)
        } else {
            guard let invite = invitation else { error = "请粘贴朋友的邀请，或直接输入房码。"; return }
            guard invite.origin == origin else { error = "邀请来自其他服务器，未加入房间。"; return }
            guard invite.code != code else { feedback = "已经在这个房间啦！"; return }
            run(.join(invite.code), activating: profile)
        }
    }

    func poke(_ target: String) {
        guard target != playerID, entries.contains(where: { $0.user_uuid == target }) else { return }
        run(.poke(target))
    }

    @MainActor
    private func sendScore(_ player: OnlinePlayer) async throws {
        for attempt in 0...1 {
            do {
                let day = try await service.scoreDay(player.origin)
                try Task.checkCancellation()
                guard let (snapshot, state) = sample(day) else {
                    throw SyncError.server("暂时无法读取积分，已跳过本次同步。")
                }
                let reply = try await service.heartbeat(player, day: day, snapshot: snapshot,
                                                        status: state, roomCode: code)
                try Task.checkCancellation()
                if let latest = reply.pokes.last { onPoke(latest.message) }
                return
            } catch SyncError.dayChanged where attempt == 0 {
                // A request that crossed midnight was rejected before any
                // write. Re-sample the new day, never replay the old payload.
                try Task.checkCancellation()
            }
        }
    }

    private enum Operation {
        case board, heartbeat, create, join(String), leave, poke(String)
    }

    /// Serialise room changes and heartbeats. Otherwise an earlier heartbeat
    /// carrying the previous room can silently undo a join or a leave.
    private func run(_ operation: Operation, activating: LobbySettings? = nil) {
        guard enabled || activating != nil, !busy, let origin = settings.origin else { return }
        let profile = activating ?? settings
        let player = OnlinePlayer(origin: origin, id: playerID, nickname: profile.nickname, shareGlobal: profile.shareGlobal)
        busy = true
        error = ""
        status = "同步中…"
        let originalInput = input
        activeTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    self.busy = false
                    self.activeTask = nil
                }
            }
            do {
                var sendHeartbeat = true
                switch operation {
                case .create, .join:
                    let target: String?
                    if case let .join(value) = operation { target = value } else { target = nil }
                    self.feedback = ""
                    let room = try await self.service.enterRoom(player, code: target)
                    try Task.checkCancellation()
                    if let activating { self.activate(activating) }
                    self.code = room.room_code
                    self.saveRoom()
                    self.entries = []
                    self.scope = "room"
                    self.period = "today"
                    if self.input == originalInput { self.input = "" }
                    if target == nil { self.copyInvitation() }
                    else { self.feedback = "已加入 \(room.room_code)，现在可以和朋友一起冲榜了。" }
                case .leave:
                    self.feedback = ""
                    try await self.service.leaveRoom(player)
                    try Task.checkCancellation()
                    self.code = ""
                    self.saveRoom()
                    self.entries = []
                    self.scope = "global"
                    self.period = "today"
                    self.feedback = "已经退出好友房。"
                case .poke(let target):
                    let reply = try await self.service.poke(player, targetUUID: target)
                    try Task.checkCancellation()
                    self.status = reply.message ?? "已隔空嘎了一下，等好友下次同步收到提醒。"
                    return
                case .board: sendHeartbeat = false
                case .heartbeat: break
                }
                if sendHeartbeat { try await self.sendScore(player) }
                // While a read is in flight the user can change filters. Only
                // publish a response that still matches the visible board.
                while !Task.isCancelled {
                    let scope = self.scope, period = self.period
                    if scope == "room" && self.code.isEmpty {
                        self.entries = []
                        self.status = "还没有好友房，创建一个或粘贴朋友的邀请吧。"
                        return
                    }
                    let board = try await self.service.fetchLeaderboard(player, scope: scope, period: period, roomCode: self.code)
                    try Task.checkCancellation()
                    guard scope == self.scope, period == self.period else { continue }
                    guard board.scope == scope, board.period == period, scope != "room" || board.room_code == self.code
                    else { throw SyncError.invalidResponse }
                    self.entries = board.entries
                    self.playerCount = board.player_count ?? board.entries.count
                    self.finishers = board.finishers ?? board.entries.filter { $0.best_streak >= 300 }.count
                    let zone = board.tz_offset_hours.map { " · UTC\($0 >= 0 ? "+" : "")\($0)" } ?? ""
                    self.status = "已同步 · \(period == "today" ? board.day_key : board.week_key)\(zone)"
                    return
                }
            } catch {
                guard !Task.isCancelled else { return }
                if case SyncError.keychain = error { self.disconnect() }
                self.status = ""
                self.error = error.localizedDescription
            }
        }
    }
}
