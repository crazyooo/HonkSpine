import Foundation

public struct LeaderboardEntry: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let title: String
    public let xp: Int
    public let isPlayer: Bool
    public let rank: Int
}

public enum LeaderboardEngine {
    private struct NPCSeed {
        let id: String
        let name: String
        let title: String
        let dailyTargetXP: Int
        let startHour: Double
        let endHour: Double
    }

    private static let seeds: [NPCSeed] = [
        NPCSeed(id: "npc-1", name: "凌晨改Bug的油焖虾", title: "碳基大虾", dailyTargetXP: 120, startHour: 10.0, endHour: 23.0),
        NPCSeed(id: "npc-2", name: "工位摸鱼小龙虾", title: "碳基大虾", dailyTargetXP: 240, startHour: 9.5, endHour: 19.0),
        NPCSeed(id: "npc-3", name: "咖啡续命低头族", title: "直板萌新", dailyTargetXP: 420, startHour: 9.0, endHour: 20.0),
        NPCSeed(id: "npc-4", name: "骨科VIP预备役", title: "直板萌新", dailyTargetXP: 680, startHour: 9.0, endHour: 21.0),
        NPCSeed(id: "npc-5", name: "护颈贴代言人", title: "护颈学徒", dailyTargetXP: 1050, startHour: 8.5, endHour: 20.5),
        NPCSeed(id: "npc-6", name: "工位人体工学柱", title: "天鹅颈卫士", dailyTargetXP: 1550, startHour: 8.5, endHour: 21.5),
        NPCSeed(id: "npc-7", name: "天鹅颈卷王", title: "脊柱战神", dailyTargetXP: 2200, startHour: 8.0, endHour: 22.0),
        NPCSeed(id: "npc-8", name: "赛博金刚脊本尊", title: "赛博金刚脊", dailyTargetXP: 3100, startHour: 8.0, endHour: 22.5),
    ]

    public static func rankTitle(for level: Int) -> String {
        switch level {
        case 1: return "碳基大虾"
        case 2...3: return "直板萌新"
        case 4...6: return "护颈学徒"
        case 7...9: return "天鹅颈卫士"
        case 10...14: return "脊柱战神"
        default: return "赛博金刚脊"
        }
    }

    public static func todayBoard(playerXP: Int, playerLevel: Int, at date: Date,
                                  calendar: Calendar = .current) -> [LeaderboardEntry] {
        let hour = Double(calendar.component(.hour, from: date)) + Double(calendar.component(.minute, from: date)) / 60.0
        let daySeed = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        var raw: [(id: String, name: String, title: String, xp: Int, isPlayer: Bool)] = seeds.enumerated().map { idx, npc in
            let progress = min(1.0, max(0.0, (hour - npc.startHour) / max(1.0, npc.endHour - npc.startHour)))
            // Slight deterministic daily variance (-8% .. +8%) so NPCs feel alive each day.
            let jitter = 0.92 + Double((daySeed * 13 + idx * 7) % 17) * 0.01
            let xp = Int(round(Double(npc.dailyTargetXP) * progress * jitter))
            return (npc.id, npc.name, npc.title, xp, false)
        }
        raw.append(("player", "你（大鹅宿主）", rankTitle(for: playerLevel), playerXP, true))
        raw.sort { a, b in
            if a.xp != b.xp { return a.xp > b.xp }
            return a.isPlayer && !b.isPlayer
        }
        return raw.enumerated().map { idx, item in
            LeaderboardEntry(id: item.id, name: item.name, title: item.title, xp: item.xp, isPlayer: item.isPlayer, rank: idx + 1)
        }
    }

    public static func dailyReportText(snapshot: GameSnapshot, board: [LeaderboardEntry], date: Date,
                                       calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let dateStr = String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        let playerRank = board.first(where: \.isPlayer)?.rank ?? board.count
        let title = rankTitle(for: snapshot.level)
        let verdict: String
        if snapshot.critiques == 0 && snapshot.todayXP >= 300 {
            verdict = "大鹅评语：今天脊柱硬得像钢筋，骨科医生直接失业！"
        } else if snapshot.perfectParries >= 2 {
            verdict = "大鹅评语：把护颈小游戏玩成只狼，极限招架大师！"
        } else if snapshot.critiques >= 5 {
            verdict = "大鹅评语：今日频繁化身油焖大虾，建议多做两套颈椎操！"
        } else {
            verdict = "大鹅评语：稳步进化中，继续保持腰板笔直！"
        }
        return """
        🦢 HonkSpine 大鹅督察 · 脊柱体检单（\(dateStr)）
        🏅 段位：Lv.\(snapshot.level)「\(title)」
        🏆 今日天梯：第 \(playerRank) / \(board.count) 名（今日 +\(snapshot.todayXP) XP · 累计 \(snapshot.totalXP) XP）
        🔥 最长连击：\(snapshot.longestStreak / 60) 分钟 · ✨ 极限招架：\(snapshot.perfectParries) 次 · ⚠️ 吃暴击：\(snapshot.critiques) 次
        💬 \(verdict)
        """
    }
}
