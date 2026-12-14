import CryptoKit
import Foundation

/// A service boundary, shared by links, account storage, room state and API requests.
/// Only a bare origin can be used. Local development is the sole exception to HTTPS.
public struct HonkOrigin: Equatable {
    public static let official = HonkOrigin("https://goose.crazymaxcode.com")!
    public let value: String

    public init?(_ input: String) {
        var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.utf8.count <= 300,
              !raw.contains(where: { $0.isWhitespace }),
              !raw.contains("%"), !raw.contains("\\") else { return nil }
        if !raw.contains("://") { raw = "https://" + raw }
        guard var c = URLComponents(string: raw),
              let scheme = c.scheme?.lowercased(),
              let host = c.host?.lowercased(), !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path == "/" || c.path.isEmpty, !raw.hasSuffix(":"),
              c.port.map({ (1...65535).contains($0) }) ?? true,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { return nil }
        c.scheme = scheme
        c.host = host
        if c.port == (scheme == "https" ? 443 : 80) { c.port = nil }
        c.path = ""
        guard let result = c.url?.absoluteString else { return nil }
        self.value = result
    }

    /// Only the server selected before upgrade may keep its existing player.
    public func playerID(_ legacyID: String, preserving owner: HonkOrigin?) -> String {
        guard self != owner else { return legacyID }
        return SHA256.hash(data: Data("HonkSpine/\(value)/\(legacyID)".utf8))
            .prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

public struct RoomInvitation: Equatable {
    public let code: String
    public let origin: HonkOrigin

    public init?(code: String, origin: HonkOrigin) {
        guard code.range(of: #"^[a-zA-Z0-9-]{4,20}\z"#, options: .regularExpression) != nil else { return nil }
        self.code = code.uppercased()
        self.origin = origin
    }

    public var link: String { "\(origin.value)/#room=\(code)" }

    public var message: String {
        "🦢 来我的大鹅督察好友房，比比谁先坐直 5 分钟！\n房码 \(code)\n\(link)"
    }

    /// Launch Services can pass arbitrary external URLs. Treat them only as a
    /// suggestion to prefill the form. The user separately confirms any join.
    public init?(deepLink url: URL) {
        guard url.absoluteString.utf8.count <= 1024,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "honkspine", c.host?.lowercased() == "join",
              c.port == nil, c.user == nil, c.password == nil, c.fragment == nil,
              c.percentEncodedPath.hasPrefix("/"),
              let items = c.queryItems, items.count == 1, items[0].name == "server",
              let raw = items[0].value, raw.contains("://"), let origin = HonkOrigin(raw)
        else { return nil }
        self.init(code: String(c.percentEncodedPath.dropFirst()), origin: origin)
    }

    /// A plain code refers to the selected server. For a complete pasted message
    /// the URL must be unambiguous; never fall back to a code from a foreign link.
    public init?(pasted text: String, current: HonkOrigin) {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 4096 else { return nil }
        if !input.contains("://") {
            self.init(code: input, origin: current)
            return
        }
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，。？！、【】「」（）“”：<>\"'()"))
        let words = input.components(separatedBy: separators)
        let links = words.filter { $0.contains("://") }
        guard links.count == 1, let url = URL(string: links[0]),
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if c.scheme?.lowercased() == "honkspine" {
            self.init(deepLink: url)
        } else {
            guard let fragment = c.percentEncodedFragment, fragment.lowercased().hasPrefix("room="),
                  let base = url.absoluteString.split(separator: "#").first,
                  let origin = HonkOrigin(String(base)) else { return nil }
            self.init(code: String(fragment.dropFirst(5)), origin: origin)
        }
        for word in words where word.range(of: #"(?i)^goose-[a-z0-9]{4}$"#, options: .regularExpression) != nil {
            guard word.uppercased() == code else { return nil }
        }
    }
}

public enum DailyBadge: Int, CaseIterable {
    case rookie = 0, star = 60, patrol = 300, captain = 900, radiant = 1800

    public init(seconds: Int) {
        self = Self.allCases.last(where: { seconds >= $0.rawValue }) ?? .rookie
    }

    public var title: String {
        switch self {
        case .rookie: return "工位小鹅"
        case .star: return "挺直新星"
        case .patrol: return "墨镜巡逻员"
        case .captain: return "金冠队长"
        case .radiant: return "发光大鹅"
        }
    }

    public var next: DailyBadge? { Self.allCases.first { $0.rawValue > rawValue } }

    public var line: String {
        switch self {
        case .rookie: return "第一局，先和我比个 60 秒？"
        case .star: return "坐直一分钟，气势八米八。"
        case .patrol: return "今天的工位，归我巡逻。"
        case .captain: return "皇冠戴稳了，等你来挑战！"
        case .radiant: return "今日已发光，起身溜达一圈。"
        }
    }
}

/// An explicit allow-list: no nickname, room, identity, cumulative XP, or image
/// can enter the poster or QR code. URL fragments stay out of HTTP requests.
public struct DailyCard: Equatable {
    public let day: String
    public let xp, best, parries, critiques: Int
    public let origin: HonkOrigin
    public var badge: DailyBadge { DailyBadge(seconds: best) }
    public var link: String { "\(origin.value)/#report=\(day).\(xp).\(best).\(parries).\(critiques)" }
    public var dateLabel: String { "\(day.prefix(4)).\(day.dropFirst(4).prefix(2)).\(day.suffix(2))" }
    public var duration: String { String(format: "%02d:%02d", best / 60, best % 60) }
    public var durationLabel: String { Self.durationLabel(seconds: best) }

    public static func durationLabel(seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60, remainder = max(seconds, 0) % 60
        if minutes == 0 { return "\(remainder) 秒" }
        if remainder == 0 { return "\(minutes) 分钟" }
        return "\(minutes) 分 \(remainder) 秒"
    }

    public init(snapshot: GameSnapshot, date: Date, calendar: Calendar = .current, origin: HonkOrigin = .official) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        day = String(format: "%04d%02d%02d", c.year!, c.month!, c.day!)
        xp = min(999_999, max(0, snapshot.todayXP))
        best = min(86_400, max(0, snapshot.longestStreak))
        parries = min(99_999, max(0, snapshot.perfectParries))
        critiques = min(99_999, max(0, snapshot.critiques))
        self.origin = origin
    }
}
