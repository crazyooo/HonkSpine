import Foundation
import HonkSpineCore
import Security

struct OnlineBoardEntry: Codable, Identifiable, Equatable {
    var id: String { user_uuid }
    let rank: Int
    let user_uuid: String
    let nickname: String
    let level: Int
    let title: String
    let xp: Int
    let total_xp: Int
    let streak_seconds: Int
    let best_streak: Int
    let parries: Int
    let critiques: Int
    let status: String
    let online: Bool
}

struct OnlineBoardResponse: Codable {
    let scope: String
    let period: String
    let day_key: String
    let week_key: String
    let tz_offset_hours: Int?
    let room_code: String?
    let room_name: String?
    let entries: [OnlineBoardEntry]
    let player_count: Int?
    let finishers: Int?
}

struct IncomingPoke: Codable, Identifiable {
    let id: Int
    let from_name: String
    let message: String
    let created_ts: Double
}

struct HeartbeatResponse: Codable {
    let ok: Bool
    let day_key: String
    let week_key: String
    let tz_offset_hours: Int?
    let accepted_today_xp: Int
    let room_code: String?
    let pokes: [IncomingPoke]
}

struct RoomResponse: Codable {
    let ok: Bool
    let room_code: String
    let room_name: String
}

struct SimpleMessageResponse: Codable {
    let ok: Bool?
    let message: String?
    let error: String?
}

struct OnlinePlayer: Equatable {
    let origin: HonkOrigin
    let id: String
    let nickname: String
    let shareGlobal: Bool
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    // A 307/308 redirect would otherwise forward the JSON payload (including the
    // account credential) to the new destination.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct ScoreDayResponse: Decodable {
    let day_key: String
    let tz_offset_hours: Int?
}

enum SyncError: LocalizedError {
    case keychain, invalidResponse, dayChanged, server(String)

    var errorDescription: String? {
        switch self {
        case .keychain: return "无法访问钥匙串，已暂停联机。请允许大鹅使用钥匙串后重新开启。"
        case .dayChanged: return "榜单日期发生变化，请核对电脑时间再同步。"
        case .invalidResponse: return "没有收到有效回复，请核对联机地址后重试。"
        case .server(let message): return message
        }
    }
}

/// v0.3 had one credential. Capture its owner once before editing settings.
/// An invalid or unknown origin can never claim the original identity later.
struct AccountScope {
    private let defaults: UserDefaults
    let owner: HonkOrigin?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let key = "onlineV03Owner"
        if let saved = defaults.string(forKey: key) {
            owner = HonkOrigin(saved)
            return
        }
        let wasOnline = defaults.bool(forKey: "onlineEnabled")
            || !(defaults.string(forKey: "onlineRoomCode") ?? "").isEmpty
        let prior = defaults.string(forKey: "onlineServerURL")
        if (defaults.string(forKey: "onlineAuthToken")?.count ?? 0) >= 16, wasOnline {
            owner = HonkOrigin(prior ?? HonkOrigin.official.value)
        } else { owner = nil }
        defaults.set(owner?.value ?? "", forKey: key)
    }

    func legacyCredential(for origin: HonkOrigin) -> String? {
        guard origin == owner, let token = defaults.string(forKey: "onlineAuthToken"),
              token.count >= 16 else { return nil }
        return token
    }

    func load(_ origin: HonkOrigin) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.honkspine.desktop.online",
            kSecAttrAccount as String: origin.value
        ]
        var result: CFTypeRef?
        var lookup = query
        lookup[kSecReturnData as String] = true
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data,
           let token = String(data: data, encoding: .utf8), token.count >= 16 {
            return token
        }
        guard status == errSecItemNotFound else { throw SyncError.keychain }

        let legacy = legacyCredential(for: origin)
        let token: String
        if let legacy, legacy.count >= 16 { token = legacy }
        else { token = UUID().uuidString + UUID().uuidString }
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw SyncError.keychain }
        if legacy != nil { defaults.removeObject(forKey: "onlineAuthToken") }
        return token
    }
}

actor OnlineSyncService {
    private let session: URLSession
    private let credential: (HonkOrigin) throws -> String
    private var tokens: [String: String] = [:]
    private var offsets: [String: Int] = [:]

    init(config: URLSessionConfiguration = .ephemeral,
         credential: @escaping (HonkOrigin) throws -> String) {
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        self.credential = credential
    }

    private func fetch<T: Decodable>(_ req: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 409, (try? JSONDecoder().decode(ScoreDayResponse.self, from: data)) != nil {
                throw SyncError.dayChanged
            }
            let detail = (try? JSONDecoder().decode(SimpleMessageResponse.self, from: data))?.error
            throw SyncError.server(detail ?? "无法同步，请检查服务器地址或稍后重试。")
        }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw SyncError.invalidResponse }
        return value
    }

    private func post<T: Decodable>(_ player: OnlinePlayer, _ endpoint: String,
                                    fields: [String: Any] = [:]) async throws -> T {
        guard let url = URL(string: player.origin.value + "/api/v1/" + endpoint) else { throw SyncError.invalidResponse }
        if tokens[player.origin.value] == nil { tokens[player.origin.value] = try credential(player.origin) }
        try Task.checkCancellation()
        var payload = fields
        payload["user_uuid"] = player.id
        payload["auth_token"] = tokens[player.origin.value]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return try await fetch(req)
    }

    /// A new origin must tell us its UTC offset before the first score leaves
    /// this Mac. Pre-v0.4 servers did not expose the offset and default to +8.
    func scoreDay(_ origin: HonkOrigin) async throws -> ScoreDay {
        if let offset = offsets[origin.value], let today = ScoreDay(at: Date(), offsetHours: offset) {
            return today
        }
        guard let url = URL(string: origin.value + "/api/v1/leaderboard?limit=1") else {
            throw SyncError.invalidResponse
        }
        let clock: ScoreDayResponse = try await fetch(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        guard let today = ScoreDay(at: Date(), offsetHours: clock.tz_offset_hours ?? 8) else {
            throw SyncError.invalidResponse
        }
        guard clock.day_key == today.key else { throw SyncError.dayChanged }
        offsets[origin.value] = today.offsetHours
        return today
    }

    func heartbeat(_ player: OnlinePlayer, day: ScoreDay, snapshot: GameSnapshot, status: String,
                   roomCode: String) async throws -> HeartbeatResponse {
        var fields: [String: Any] = [
            "day_key": day.key, "tz_offset_hours": day.offsetHours, "nickname": player.nickname,
            "level": snapshot.level, "total_xp": snapshot.totalXP,
            "today_xp": snapshot.todayXP, "streak_seconds": Int(snapshot.streak),
            "longest_streak": snapshot.longestStreak, "critiques": snapshot.critiques,
            "perfect_parries": snapshot.perfectParries, "status": status, "share_global": player.shareGlobal
        ]
        if !roomCode.isEmpty { fields["room_code"] = roomCode }
        do {
            let reply: HeartbeatResponse = try await post(player, "heartbeat", fields: fields)
            guard reply.ok else { throw SyncError.invalidResponse }
            if let offset = reply.tz_offset_hours { offsets[player.origin.value] = offset }
            return reply
        } catch SyncError.dayChanged {
            offsets[player.origin.value] = nil
            throw SyncError.dayChanged
        }
    }

    func fetchLeaderboard(_ player: OnlinePlayer, scope: String, period: String,
                          roomCode: String) async throws -> OnlineBoardResponse {
        guard var comps = URLComponents(string: player.origin.value + "/api/v1/leaderboard") else {
            throw SyncError.invalidResponse
        }
        var items = [URLQueryItem(name: "scope", value: scope), URLQueryItem(name: "period", value: period)]
        if scope == "room" { items.append(URLQueryItem(name: "room_code", value: roomCode)) }
        comps.queryItems = items
        guard let url = comps.url else { throw SyncError.invalidResponse }
        let reply: OnlineBoardResponse = try await fetch(URLRequest(url: url))
        if let offset = reply.tz_offset_hours { offsets[player.origin.value] = offset }
        return reply
    }

    func enterRoom(_ player: OnlinePlayer, code: String?) async throws -> RoomResponse {
        var fields: [String: Any] = ["nickname": player.nickname, "share_global": player.shareGlobal]
        if let code { fields["room_code"] = code }
        else { fields["room_name"] = "\(player.nickname.prefix(8))的护颈小队" }
        let reply: RoomResponse = try await post(player, code == nil ? "rooms" : "rooms/join", fields: fields)
        guard reply.ok, RoomInvitation(code: reply.room_code, origin: player.origin) != nil,
              code == nil || code == reply.room_code else { throw SyncError.invalidResponse }
        return reply
    }

    func leaveRoom(_ player: OnlinePlayer) async throws {
        let reply: SimpleMessageResponse = try await post(player, "rooms/leave")
        guard reply.ok == true else { throw SyncError.invalidResponse }
    }

    func poke(_ player: OnlinePlayer, targetUUID: String) async throws -> SimpleMessageResponse {
        try await post(player, "poke", fields: ["target_uuid": targetUUID])
    }
}
