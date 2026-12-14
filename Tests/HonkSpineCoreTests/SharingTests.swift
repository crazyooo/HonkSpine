import Foundation
import Testing
@testable import HonkSpineCore

struct SharingTests {
    @Test func testServerBoundary() throws {
        #expect(HonkOrigin(" GoOsE.crazymaxcode.com:443/ ") == .official)
        #expect(HonkOrigin("http://localhost:8787")?.value == "http://localhost:8787")
        #expect(HonkOrigin("http://127.0.0.1:8787/")?.value == "http://127.0.0.1:8787")
        #expect(HonkOrigin("http://[::1]:8787/")?.value == "http://[::1]:8787")
        for value in ["", "http://goose.crazymaxcode.com", "https://a@b.example",
                      "https://example.org:70000", "https://goose.example/path",
                      "https://goose.example#room=1234", "https://example.org/?id=1",
                      "https://some.example\\@example.org", "mailto://goose.example",
                      "file:///tmp", "https://127.0.0.1%20"] {
            #expect(HonkOrigin(value) == nil)
        }
        let id = UUID().uuidString
        let userA = try #require(HonkOrigin("https://a.example"))
        let userB = try #require(HonkOrigin("https://b.example"))
        #expect(HonkOrigin.official.playerID(id, preserving: .official) == id)
        #expect(userA.playerID(id, preserving: .official) != id)
        #expect(userA.playerID(id, preserving: nil) != userB.playerID(id, preserving: nil))
        #expect(userA.playerID(id, preserving: nil) == HonkOrigin("https://a.example:443")?.playerID(id, preserving: nil))
        #expect(userA.playerID(id, preserving: userA) == id)
        #expect(HonkOrigin.official.playerID(id, preserving: userA) != id)
        #expect(HonkOrigin.official.playerID(id, preserving: nil) != id)
    }

    @Test func testParseRoomAcrossPlatforms() throws {
        let room = try #require(RoomInvitation(code: "GOOSE-ABCD", origin: .official))
        #expect(room.link == "https://goose.crazymaxcode.com/#room=GOOSE-ABCD")
        #expect(RoomInvitation(pasted: room.message, current: .official) == room)
        #expect(RoomInvitation(pasted: room.link + "。", current: .official) == room)
        #expect(RoomInvitation(pasted: " goose-abcd \n", current: .official) == room)
        #expect(RoomInvitation(pasted: "C4RT", current: .official)?.code == "C4RT")
        let link = try #require(URL(string: "honkspine://join/GOOSE-ABCD?server=https%3A%2F%2Fgoose.crazymaxcode.com"))
        #expect(RoomInvitation(deepLink: link) == room)
        #expect(RoomInvitation(pasted: link.absoluteString, current: .official) == room)
        let other = try #require(HonkOrigin("https://friends.example"))
        let mismatch = try #require(RoomInvitation(pasted: room.message, current: other))
        #expect(mismatch.origin != other)
        #expect(mismatch.origin == .official)
        let local = try #require(RoomInvitation(pasted: "http://localhost:8787/#room=goose-f00d", current: .official))
        #expect(local.origin.value == "http://localhost:8787")
        #expect(local.code == "GOOSE-F00D")
    }

    @Test func testRejectAmbiguousOrUnsafeInvitations() throws {
        for input in [
            "好友房 GOOSE-A1B2\nhttps://a.example/#room=GOOSE-B2C3",
            "GOOSE-X!@#", "你好你好", "abc", String(repeating: "A", count: 21),
            "GOOSE-A1B2\nhttps://a.example/#room=GOOSE-A1B2 https://b.example/#room=GOOSE-A1B2",
            "https://a.example/?token=x#room=GOOSE-ABCD", "https://a@b.example/#room=GOOSE-ABCD",
            "https://a.example/anything#room=GOOSE-ABCD", "http://a.example/#room=GOOSE-A1B2",
            "https://a.example/#room=GOOSE-ABCD&server=b.example", "https://a.example/#report=20261214.10.60.0.1",
            "honkspine://join/GOOSE-A1B2", "honkspine://other/GOOSE-ABCD?server=https%3A%2F%2Fexample.org",
            "honkspine://join/GOOSE-ABCD?server=http%3A%2F%2Fexample.org",
            "honkspine://join/GOOSE-ABCD?server=https%3A%2F%2Fexample.org&server=https%3A%2F%2Fexample.org",
            "honkspine://join/GOOSE-ABCD?server=https%3A%2F%2Fexample.org#extra",
            "honkspine://join/foo/GOOSE-ABCD?server=https%3A%2F%2Fexample.org",
            "honkspine://join/GOOSE-%2F?server=https%3A%2F%2Fexample.org"
        ] {
            #expect(RoomInvitation(pasted: input, current: .official) == nil)
        }
    }

    @Test func testBadgeThresholds() {
        let values = [(-1, "工位小鹅"), (0, "工位小鹅"), (59, "工位小鹅"), (60, "挺直新星"),
                      (299, "挺直新星"), (300, "墨镜巡逻员"), (899, "墨镜巡逻员"), (900, "金冠队长"),
                      (1799, "金冠队长"), (1800, "发光大鹅"), (86400, "发光大鹅")]
        for (seconds, title) in values { #expect(DailyBadge(seconds: seconds).title == title) }
        #expect(DailyBadge.star.next == .patrol)
        #expect(DailyBadge.radiant.next == nil)
    }

    @Test func testAnonymousCardProtocolLocalDateAndBounds() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let at = Date(timeIntervalSince1970: 20 * 3600)
        let snapshot = GameSnapshot(totalXP: 274_123, level: 12, todayXP: 511, longestStreak: 1004,
                                    critiques: 3, perfectParries: 2, streak: 1, deltaVsYesterdayAtSameTime: 9)
        let card = DailyCard(snapshot: snapshot, date: at, calendar: local)
        #expect(card.link == "https://goose.crazymaxcode.com/#report=19700102.511.1004.2.3")
        #expect(card.dateLabel == "1970.01.02")
        #expect(card.duration == "16:44")
        #expect(card.durationLabel == "16 分 44 秒")
        #expect(card.badge == .captain)
        let high = GameSnapshot(totalXP: 2_000_000, level: 1, todayXP: Int.max, longestStreak: Int.max,
                                critiques: Int.max, perfectParries: -1, streak: 1, deltaVsYesterdayAtSameTime: nil)
        let custom = try #require(HonkOrigin("https://custom.example"))
        let capped = DailyCard(snapshot: high, date: at, calendar: local, origin: custom)
        #expect(capped.link == "https://custom.example/#report=19700102.999999.86400.0.99999")
        let board = LeaderboardEngine.todayBoard(playerXP: snapshot.todayXP, playerLevel: snapshot.level, at: at)
        let text = LeaderboardEngine.dailyReportText(snapshot: snapshot, board: board, date: at, calendar: local, origin: custom)
        #expect(text.contains("单机"))
        #expect(text.contains("https://custom.example/#report=19700102.511.1004.2.3"))
        #expect(!text.contains("274123"))
    }
}
