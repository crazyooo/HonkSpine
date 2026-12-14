import HonkSpineCore
import SwiftUI
import UniformTypeIdentifiers

// Select the property wrapper explicitly. Newer command-line-only Swift SDKs
// expose an overloaded @State macro without shipping its SwiftUI macro plug-in.
typealias LocalState<Value> = SwiftUI.State<Value>

enum ShareDestination: Identifiable {
    case friends
    case poster(PosterContent, String)

    var id: String {
        switch self {
        case .friends: return "friends"
        case .poster(let card, _): return card.link
        }
    }
}

struct ShareButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var fill = GooseInk.mint

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12.5, weight: .bold))
            .foregroundStyle(GooseInk.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(fill.opacity(configuration.isPressed ? 0.74 : 1), in: RoundedRectangle(cornerRadius: 9))
            .opacity(enabled ? 1 : 0.48)
            .contentShape(Rectangle())
    }
}

struct BadgeActions: View {
    let seconds: Int
    let report: () -> Void
    let invite: () -> Void

    var body: some View {
        let badge = DailyBadge(seconds: seconds)
        let next = badge.next
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "medal.fill").foregroundStyle(GooseInk.gold)
                Text(badge.title).font(.system(size: 14, weight: .heavy))
                Spacer()
                Text("今日最长 \(DailyCard.durationLabel(seconds: seconds))")
                    .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
            }
            GeometryReader { geo in
                let progress = min(1, Double(seconds) / Double(next?.rawValue ?? 1800))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(GooseInk.gold).frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 6)
            Text(next.map { "连击 \($0.rawValue / 60) 分钟，就能解锁「\($0.title)」" }
                 ?? "今日勋章已集齐，起身活动一下吧。")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.77))
            HStack(spacing: 8) {
                Button(action: report) { Label("晒战报", systemImage: "square.and.arrow.up") }
                    .buttonStyle(ShareButtonStyle())
                Button(action: invite) { Label("邀朋友", systemImage: "person.2.fill") }
                    .buttonStyle(ShareButtonStyle(fill: GooseInk.gold))
            }
        }
        .padding(11)
        .background(GooseInk.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(GooseInk.mint.opacity(0.24)))
    }
}

struct PosterSheet: View {
    let content: PosterContent
    let message: String
    let showFriends: () -> Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var preview: NSImage?
    @LocalState private var png: Data?
    @LocalState private var feedback = ""

    private var isRoom: Bool { content.report == nil }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            Group {
                if let preview {
                    Image(nsImage: preview)
                        .resizable().interpolation(.high).scaledToFit()
                        .accessibilityLabel(message)
                } else if feedback.isEmpty {
                    ProgressView("正在生成卡片")
                } else {
                    Text("图片暂时不可用，仍可复制文字。")
                }
            }
            .frame(width: 306, height: 408)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(isRoom ? "好友邀请卡" : "今日战报").font(.system(size: 22, weight: .heavy))
                    Spacer()
                    Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Text(isRoom
                     ? "邀请卡包含房码。拿到图片的人可以查看房间榜单，也可以加入房间。"
                     : "卡片只含日期和今日成绩。扫码可看战报，昵称、房码和摄像头画面都不会出现在图里。")
                    .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.white.opacity(0.8))
                Text(URL(string: content.link)?.host ?? "")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(GooseInk.mint)
                    .lineLimit(1).truncationMode(.middle)
                Button(action: copyImage) { Label("复制图片", systemImage: "photo.on.rectangle") }
                    .buttonStyle(ShareButtonStyle())
                    .disabled(png == nil)
                HStack {
                    Button(action: save) { Label("保存 PNG", systemImage: "arrow.down.to.line") }
                        .disabled(png == nil)
                    if let preview {
                        let picture = Image(nsImage: preview)
                        ShareLink(item: picture, preview: SharePreview("大鹅督察", image: picture)) {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                Button(isRoom ? "复制邀请和链接" : "复制战报文案和链接") {
                    NSPasteboard.general.clearContents()
                    feedback = NSPasteboard.general.setString(message, forType: .string)
                        ? "文字已复制，可以粘贴到聊天里了。" : "复制失败，请重试。"
                }
                Text(verbatim: message)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.72))
                    .textSelection(.enabled)
                    .lineLimit(7).truncationMode(.middle)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                if !feedback.isEmpty {
                    Text(feedback).font(.callout).foregroundStyle(GooseInk.mint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button(isRoom ? "返回好友房" : "邀朋友来比一局", action: showFriends)
                    .buttonStyle(.plain).foregroundStyle(GooseInk.gold)
            }
            .frame(width: 236, height: 408)
        }
        .padding(24)
        .preferredColorScheme(.dark)
        .task(id: content.link) {
            guard let image = DailyPoster.render(content),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                feedback = "图片生成失败，请试试文字分享。"
                return
            }
            preview = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            png = data
        }
    }

    private func copyImage() {
        guard let png else { return }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = preview?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        NSPasteboard.general.clearContents()
        feedback = NSPasteboard.general.writeObjects([item]) ? "图片已复制，直接粘贴发给朋友。" : "图片复制失败，请重试。"
    }

    private func save() {
        guard let png else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "HonkSpine-\(content.report?.day ?? "Invitation").png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try png.write(to: url, options: .atomic)
            feedback = "已保存 \(url.lastPathComponent)"
        } catch { feedback = "图片未保存，请检查目标文件夹权限。" }
    }
}

struct FriendsSheet: View {
    @Bindable var lobby: OnlineLobby
    let showInvitation: (RoomInvitation) -> Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var draft: LobbySettings
    @LocalState private var customServer: Bool
    @LocalState private var confirmLeave = false

    init(lobby: OnlineLobby, showInvitation: @escaping (RoomInvitation) -> Void) {
        self.lobby = lobby
        self.showInvitation = showInvitation
        _draft = State(initialValue: lobby.settings)
        _customServer = State(initialValue: lobby.settings.origin != .official)
    }

    private var changed: Bool { draft != lobby.settings }
    private var ready: Bool { lobby.enabled && !lobby.busy && !changed }
    private var canEnter: Bool {
        !lobby.busy && !draft.cleanName.isEmpty && draft.origin != nil && draft.origin == lobby.settings.origin
    }

    private var panelHeight: CGFloat {
        let compact = !lobby.enabled && target != nil && target?.code != lobby.code
        let base: CGFloat = lobby.currentRoom != nil ? 464 : (compact ? 350 : 410)
        return base + (customServer ? 36 : 0)
    }

    private var joinLabel: String {
        if !lobby.enabled { return lobby.code.isEmpty ? "开启联机并加入" : "开启联机并换房" }
        if changed { return lobby.code.isEmpty ? "保存并加入" : "保存并换房" }
        return lobby.code.isEmpty ? "确认加入" : "确认换房"
    }
    private var target: RoomInvitation? {
        guard let invite = lobby.invitation, invite.origin == lobby.settings.origin else { return nil }
        return invite
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let image = GooseInk.mascot {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 53, height: 53)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("比比谁先坐直 5 分钟").font(.system(size: 21, weight: .heavy))
                    Text("好友房 · macOS 和 Windows 都能玩")
                        .font(.callout).foregroundStyle(GooseInk.mint)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    settingsPanel.disabled(lobby.busy)
                    joinPanel
                    if let room = lobby.currentRoom {
                        roomPanel(room)
                    } else if lobby.input.isEmpty {
                        Button { lobby.enterRoom(draft: draft, create: true) } label: {
                            Label(lobby.enabled ? "创建好友房并复制邀请" : "开启联机、创建好友房并复制邀请",
                                  systemImage: "person.badge.plus")
                        }
                        .buttonStyle(ShareButtonStyle())
                        .disabled(!canEnter)
                    }
                    if !lobby.error.isEmpty {
                        Text(lobby.error).foregroundStyle(.orange)
                    } else if !lobby.feedback.isEmpty {
                        Text(lobby.feedback).foregroundStyle(GooseInk.mint)
                    } else if lobby.busy {
                        Text("正在和服务器同步…").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 3).padding(.horizontal, 5)
            }
        }
        .padding(20)
        .frame(width: 510, height: panelHeight)
        .preferredColorScheme(.dark)
        .onChange(of: lobby.settings) { _, updated in draft = updated }
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("联机昵称")
                TextField("起个昵称", text: $draft.nickname).textFieldStyle(.roundedBorder)
                    .onChange(of: draft.nickname) { _, value in
                        if value.count > 20 { draft.nickname = String(value.prefix(20)) }
                    }
                Toggle("参加全服榜", isOn: $draft.shareGlobal)
                    .toggleStyle(.checkbox)
            }
            if customServer {
                TextField("HTTPS 服务器首页", text: $draft.address).textFieldStyle(.roundedBorder)
            }
            HStack {
                Text(draft.origin?.value ?? "检查联机地址")
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Button(customServer ? "收起地址" : "更改服务器") { customServer.toggle() }
                    .buttonStyle(.plain).foregroundStyle(GooseInk.mint)
            }
            Text("开启后会同步昵称、成绩、当前状态和房间信息。"
                 + (draft.shareGlobal ? "全服榜公开可见。" : "仅向持有房码的人展示。")
                 + "摄像头画面留在本机。")
                .foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            if lobby.enabled || target == nil || target?.code == lobby.code || draft.origin != lobby.settings.origin {
                HStack {
                    if lobby.enabled {
                        Button("关闭联机") {
                            lobby.disconnect()
                            draft = lobby.settings
                        }
                    }
                    Spacer()
                    Button(lobby.enabled ? "保存联机设置" : "仅保存并开启联机") {
                        lobby.configure(draft)
                        if lobby.enabled && lobby.error.isEmpty { draft = lobby.settings }
                    }
                    .disabled(lobby.busy || (lobby.enabled && !changed) || draft.cleanName.isEmpty || draft.origin == nil)
                }
            }
        }
        .padding(12)
        .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
    }

    private func roomPanel(_ room: RoomInvitation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("我的好友房").font(.system(size: 12, weight: .bold))
                Text(room.code).font(.system(size: 16, weight: .bold, design: .monospaced))
                    .textSelection(.enabled).foregroundStyle(GooseInk.gold)
                Spacer()
                Button("退房") { confirmLeave = true }
                    .disabled(!ready)
                    .confirmationDialog("确认退出 \(room.code) 吗？", isPresented: $confirmLeave) {
                        Button("退出好友房", role: .destructive) { lobby.leave() }
                        Button("取消", role: .cancel) {}
                    }
            }
            HStack(spacing: 7) {
                Button("复制邀请") { lobby.copyInvitation() }.buttonStyle(ShareButtonStyle())
                Button("邀请卡") { showInvitation(room) }.buttonStyle(ShareButtonStyle(fill: GooseInk.gold))
                Button("只复制房码") { lobby.copyInvitation(codeOnly: true) }
            }
            .disabled(changed || lobby.busy)
            Text("有房码的人可看榜和加入，请只发给想邀请的朋友。").foregroundStyle(.secondary)
        }
    }

    private var joinPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(target != nil ? "收到好友房邀请" : "收到朋友的邀请？").font(.system(size: 13, weight: .bold))
            TextField("粘贴整段邀请、链接或 GOOSE-XXXX", text: $lobby.input, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.roundedBorder)
            HStack {
                Group {
                    if let invite = lobby.invitation, invite.origin != lobby.settings.origin {
                        Text("邀请来自 \(invite.origin.value)，与当前服务器不符。").foregroundStyle(.orange)
                    } else if let invite = target {
                        if lobby.code == invite.code {
                            Text("已在 \(invite.code) 房间中。")
                        } else {
                            Text("加入 \(invite.code)" + (lobby.code.isEmpty ? "" : " 将离开 \(lobby.code)")
                                 + (draft.origin == lobby.settings.origin ? "" : " · 请先保存联机设置"))
                        }
                    } else if !lobby.input.isEmpty {
                        Text("请检查邀请是否完整，或直接粘贴房码。").foregroundStyle(.orange)
                    } else {
                        Text("连续坐直 5 分钟，就能在房间榜点亮勋章。").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if target != nil && target?.code != lobby.code {
                    Button(joinLabel) { lobby.enterRoom(draft: draft, create: false) }
                        .buttonStyle(ShareButtonStyle())
                        .frame(width: 144)
                        .disabled(!canEnter)
                }
            }
        }
    }
}
