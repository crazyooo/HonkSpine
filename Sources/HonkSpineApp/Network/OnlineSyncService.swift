import Foundation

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
    let room_code: String?
    let room_name: String?
    let entries: [OnlineBoardEntry]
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

final class OnlineSyncService {
    private let session: URLSession
    let authToken: String

    init(defaults: UserDefaults = .standard) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        self.session = URLSession(configuration: config)
        if let existing = defaults.string(forKey: "onlineAuthToken"), existing.count >= 16 {
            self.authToken = existing
        } else {
            let fresh = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            defaults.set(fresh, forKey: "onlineAuthToken")
            self.authToken = fresh
        }
    }

    private func normalizedBase(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "https://" + trimmed }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return URL(string: trimmed)
    }

    func webBoardURL(baseURL: String) -> URL? {
        normalizedBase(baseURL)
    }

    private func post<T: Decodable>(baseURL: String, path: String, payload: [String: Any],
                                    completion: @escaping (Result<T, Error>) -> Void) {
        guard let base = normalizedBase(baseURL), let url = URL(string: base.absoluteString + path) else {
            completion(.failure(NSError(domain: "HonkSpine", code: -1, userInfo: [NSLocalizedDescriptionKey: "服务器地址格式无效"])))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            completion(.failure(NSError(domain: "HonkSpine", code: -2, userInfo: [NSLocalizedDescriptionKey: "请求编码失败"])))
            return
        }
        req.httpBody = body
        session.dataTask(with: req) { data, resp, err in
            DispatchQueue.main.async {
                if let err { completion(.failure(err)); return }
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard let data else {
                    completion(.failure(NSError(domain: "HonkSpine", code: status, userInfo: [NSLocalizedDescriptionKey: "服务器无响应"])))
                    return
                }
                if (200..<300).contains(status) {
                    do { completion(.success(try JSONDecoder().decode(T.self, from: data))) }
                    catch { completion(.failure(error)) }
                } else {
                    let msg = (try? JSONDecoder().decode(SimpleMessageResponse.self, from: data))?.error ?? "请求失败 (HTTP \(status))"
                    completion(.failure(NSError(domain: "HonkSpine", code: status, userInfo: [NSLocalizedDescriptionKey: msg])))
                }
            }
        }.resume()
    }

    func heartbeat(baseURL: String, userUUID: String, nickname: String, level: Int, totalXP: Int,
                   todayXP: Int, streakSeconds: Int, longestStreak: Int, critiques: Int, perfectParries: Int,
                   status: String, roomCode: String?, shareGlobal: Bool,
                   completion: @escaping (Result<HeartbeatResponse, Error>) -> Void) {
        var payload: [String: Any] = [
            "user_uuid": userUUID,
            "auth_token": authToken,
            "nickname": nickname,
            "level": level,
            "total_xp": totalXP,
            "today_xp": todayXP,
            "streak_seconds": streakSeconds,
            "longest_streak": longestStreak,
            "critiques": critiques,
            "perfect_parries": perfectParries,
            "status": status,
            "share_global": shareGlobal,
        ]
        if let roomCode, !roomCode.isEmpty { payload["room_code"] = roomCode }
        post(baseURL: baseURL, path: "/api/v1/heartbeat", payload: payload, completion: completion)
    }

    func fetchLeaderboard(baseURL: String, scope: String, period: String, roomCode: String?,
                          completion: @escaping (Result<OnlineBoardResponse, Error>) -> Void) {
        guard let base = normalizedBase(baseURL),
              var comps = URLComponents(string: base.absoluteString + "/api/v1/leaderboard") else {
            completion(.failure(NSError(domain: "HonkSpine", code: -1, userInfo: [NSLocalizedDescriptionKey: "服务器地址格式无效"])))
            return
        }
        var items = [URLQueryItem(name: "scope", value: scope), URLQueryItem(name: "period", value: period)]
        if scope == "room", let roomCode, !roomCode.isEmpty {
            items.append(URLQueryItem(name: "room_code", value: roomCode))
        }
        comps.queryItems = items
        guard let url = comps.url else { return }
        session.dataTask(with: url) { data, resp, err in
            DispatchQueue.main.async {
                if let err { completion(.failure(err)); return }
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard let data else {
                    completion(.failure(NSError(domain: "HonkSpine", code: status, userInfo: [NSLocalizedDescriptionKey: "服务器无响应"])))
                    return
                }
                if (200..<300).contains(status) {
                    do { completion(.success(try JSONDecoder().decode(OnlineBoardResponse.self, from: data))) }
                    catch { completion(.failure(error)) }
                } else {
                    let msg = (try? JSONDecoder().decode(SimpleMessageResponse.self, from: data))?.error ?? "拉取榜单失败 (HTTP \(status))"
                    completion(.failure(NSError(domain: "HonkSpine", code: status, userInfo: [NSLocalizedDescriptionKey: msg])))
                }
            }
        }.resume()
    }

    func createRoom(baseURL: String, userUUID: String, nickname: String, roomName: String,
                    completion: @escaping (Result<RoomResponse, Error>) -> Void) {
        post(baseURL: baseURL, path: "/api/v1/rooms", payload: [
            "user_uuid": userUUID, "auth_token": authToken, "nickname": nickname, "room_name": roomName
        ], completion: completion)
    }

    func joinRoom(baseURL: String, userUUID: String, nickname: String, roomCode: String,
                  completion: @escaping (Result<RoomResponse, Error>) -> Void) {
        post(baseURL: baseURL, path: "/api/v1/rooms/join", payload: [
            "user_uuid": userUUID, "auth_token": authToken, "nickname": nickname, "room_code": roomCode
        ], completion: completion)
    }

    func leaveRoom(baseURL: String, userUUID: String,
                   completion: @escaping (Result<SimpleMessageResponse, Error>) -> Void) {
        post(baseURL: baseURL, path: "/api/v1/rooms/leave", payload: [
            "user_uuid": userUUID, "auth_token": authToken
        ], completion: completion)
    }

    func poke(baseURL: String, userUUID: String, targetUUID: String,
              completion: @escaping (Result<SimpleMessageResponse, Error>) -> Void) {
        post(baseURL: baseURL, path: "/api/v1/poke", payload: [
            "user_uuid": userUUID, "auth_token": authToken, "target_uuid": targetUUID
        ], completion: completion)
    }
}
