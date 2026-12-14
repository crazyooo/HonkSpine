import HonkSpineCore
import SwiftUI

struct RankingPane: View {
    @ObservedObject var model: AppCoordinator
    private var lobby: OnlineLobby { model.lobby }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("大鹅天梯", systemImage: "list.number").deskTitle()
                Spacer()
                Button("联机与好友房", action: model.showFriends).deskLink()
            }
            HStack(spacing: 6) {
                boardButton("单机")
                boardButton("全服日榜", scope: "global")
                boardButton("全服周榜", scope: "global", period: "week")
                boardButton("好友房", scope: "room")
            }
            if model.leaderboardOnlineTab { online } else { local }
        }
        .padding(17).deskCard()
    }

    private func boardButton(_ label: String, scope: String? = nil, period: String = "today") -> some View {
        let selected = scope == nil ? !model.leaderboardOnlineTab :
            model.leaderboardOnlineTab && lobby.scope == scope && (scope == "room" || lobby.period == period)
        return Button {
            model.leaderboardOnlineTab = scope != nil
            if let scope {
                lobby.changeBoard(scope: scope, period: period)
                if scope == "room" && lobby.code.isEmpty { model.showFriends() }
            }
        } label: {
            Text(label).font(.system(size: 12, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 33)
                .foregroundStyle(selected ? GooseInk.paper : GooseInk.ink)
                .background(selected ? GooseInk.ink : GooseInk.softMint, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var local: some View {
        let entries = model.todayLeaderboard()
        let me = entries.first(where: \.isPlayer)
        let above = me.flatMap { mine in entries.first { $0.rank == mine.rank - 1 } }
        let level = model.snapshot?.level ?? 1
        let spent = (1..<max(1, level)).reduce(0) { $0 + GameStatsStore.xpNeededForNextLevel($1) }
        let xp = (model.snapshot?.totalXP ?? 0) - spent
        let goal = GameStatsStore.xpNeededForNextLevel(level)
        HStack {
            Text("Lv.\(level)  \(LeaderboardEngine.rankTitle(for: level))").fontWeight(.bold)
            Spacer()
            Text("升级进度 \(xp) / \(goal) XP").deskDetail()
        }
        DeskTrack(value: Double(xp) / Double(goal), height: 9)
        if let me, let above {
            Text("8 位虚拟对手 · 距上一名还差 \(max(1, above.xp - me.xp)) XP").deskDetail()
        } else {
            Text("超过 8 位虚拟对手，今天你领跑！").deskDetail()
        }
        VStack(spacing: 3) {
            ForEach(entries) { item in
                row(rank: item.rank, name: item.name, xp: item.xp, me: item.isPlayer)
            }
        }
    }

    @ViewBuilder private var online: some View {
        let room = lobby.scope == "room"
        HStack {
            if room, lobby.enabled, !lobby.code.isEmpty {
                Text(lobby.code).bold().textSelection(.enabled)
                Button(lobby.period == "today" ? "看周榜" : "看日榜") {
                    lobby.changeBoard(scope: "room", period: lobby.period == "today" ? "week" : "today")
                }.deskLink()
            }
            Spacer()
            Button("网页榜 ↗", action: model.openWebLeaderboard).deskLink()
            Button(lobby.busy ? "同步中…" : "刷新", action: lobby.sync)
                .deskLink().disabled(lobby.busy || !lobby.enabled)
        }
        if !lobby.error.isEmpty {
            Text(lobby.error).foregroundStyle(GooseInk.warning).font(.callout)
        } else if !lobby.status.isEmpty {
            Text(lobby.status).deskDetail()
        }
        if !lobby.enabled || (room && lobby.code.isEmpty) {
            Text(lobby.enabled ? "创建一个好友房，或粘贴朋友的邀请。" : "开启联机后可以和朋友比成绩。是否公开上榜由你选择。")
                .deskDetail()
            Button(lobby.enabled ? "管理好友房" : "联机设置", action: model.showFriends)
                .buttonStyle(DeskButton(fill: GooseInk.mint, expand: true))
        } else {
            if room {
                Text("\(lobby.finishers) / \(lobby.playerCount) 人完成 5 分钟挑战")
                    .fontWeight(.bold).foregroundStyle(GooseInk.green)
            }
            if lobby.entries.isEmpty && !lobby.busy { Text("暂时还没有人上榜。").deskDetail() }
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(lobby.entries) { item in
                        row(rank: item.rank, name: item.nickname, xp: item.xp,
                            me: item.user_uuid.lowercased() == lobby.playerID.lowercased(), online: item)
                    }
                }
            }
            .frame(height: lobby.entries.isEmpty ? 1 : 314)
        }
    }

    private func row(rank: Int, name: String, xp: Int, me: Bool, online: OnlineBoardEntry? = nil) -> some View {
        HStack(spacing: 7) {
            Text("#\(rank)").font(.system(size: 13, weight: .bold, design: .rounded))
                .frame(minWidth: 28, alignment: .leading)
            if let online {
                let color = online.status == "critical" ? GooseInk.warning :
                    online.status == "warning" ? GooseInk.gold : online.status == "good" ? GooseInk.green : GooseInk.muted
                Circle().fill(online.online ? color : GooseInk.ink.opacity(0.25)).frame(width: 8, height: 8)
                    .accessibilityLabel(online.online ? "在线" : "离线")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).truncationMode(.middle)
                if let online, lobby.scope == "room" {
                    Text("最长 \(deskClock(online.best_streak)) · " + (online.best_streak >= 300 ? "已达标" : "未达标"))
                        .deskDetail()
                }
            }
            Spacer(minLength: 1)
            Text("\(xp) XP").fontWeight(.bold)
            if let online, !me {
                Button("嘎") { lobby.poke(online.user_uuid) }
                    .help("隔空嘎 \(name) 一下")
                    .buttonStyle(DeskButton(fill: GooseInk.gold, size: 11, height: 25)).disabled(lobby.busy)
            }
        }
        .fontWeight(me ? .bold : .regular)
        .padding(.horizontal, 8).padding(.vertical, 8)
        .background(me ? GooseInk.softMint : .clear, in: RoundedRectangle(cornerRadius: 7))
    }
}
