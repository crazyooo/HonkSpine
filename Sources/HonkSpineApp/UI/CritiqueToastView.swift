import HonkSpineCore
import SwiftUI

struct CritiqueToastView: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        ZStack {
            if model.reminderVisible {
                ReminderSurface(model: model, screen: nil).id(model.toastID)
            }
        }.frame(width: 408, height: 248)
    }
}

struct FullScreenCritiqueView: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        GeometryReader { geo in
            ReminderSurface(model: model, screen: geo.size)
        }
    }
}

private struct ReminderSurface: View {
    @ObservedObject var model: AppCoordinator
    let screen: CGSize?

    var body: some View {
        if let start = model.previewStarted {
            TimelineView(.periodic(from: start, by: 0.05)) { tick in
                surface(.preview(elapsed: tick.date.timeIntervalSince(start)))
            }
        } else {
            surface(ReminderFeedback(holding: model.holdingUpright, seconds: model.recoveryProgress * 2))
        }
    }

    private func surface(_ feedback: ReminderFeedback) -> some View {
        let layout = screen.map { ReminderLayout(screen: $0, vivid: model.vividReminders) } ?? .corner
        return ZStack {
            if screen != nil {
                if model.vividReminders {
                    ReminderBackdrop(tint: feedback.accent).equatable()
                        .animation(.easeInOut(duration: 0.28), value: feedback.holding)
                } else {
                    Color(red: 8/255, green: 34/255, blue: 29/255).opacity(0.78).ignoresSafeArea()
                }
            }
            ReminderCard(model: model, layout: layout, feedback: feedback)
                .overlay(alignment: .bottom) {
                    if !layout.compact && !model.simulated && !model.subtitle.isEmpty &&
                        !feedback.holding && (screen?.height ?? 0) >= 520 {
                        Text(model.subtitle)
                            .lineLimit(1).font(.system(size: max(14, 15 * layout.scale), weight: .semibold))
                            .foregroundStyle(GooseInk.paper).padding(.horizontal, 16).padding(.vertical, 7)
                            .background(GooseInk.ink, in: Capsule()).offset(y: max(52, 48 * layout.scale))
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ReminderCard: View {
    @ObservedObject var model: AppCoordinator
    let layout: ReminderLayout
    let feedback: ReminderFeedback
    private var compact: Bool { layout.compact }
    private var vivid: Bool { model.vividReminders }
    private var scale: CGFloat { vivid ? max(1, layout.scale) : 1 }
    private var actionSize: CGFloat { compact ? 11.5 : 14 * min(scale, 1.35) }
    private var actionHeight: CGFloat { compact ? 30 : 41 * min(scale, 1.35) }

    private var xp: Int { model.snapshot?.totalXP ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if vivid {
                    VividReminderHeader(layout: layout, feedback: feedback, reason: model.reason,
                                        preview: model.simulated, caption: model.subtitle)
                } else {
                    header
                }
            }
            .overlay(alignment: .topTrailing) { closeButton }
            Rectangle().fill(GooseInk.ink).frame(height: 2)
            VStack(spacing: compact ? 9 : 20 * scale) {
                recovery
                if model.simulated {
                    HStack {
                        Text("模拟恢复，不扣分")
                            .font(.system(size: actionSize, weight: .medium))
                            .foregroundStyle(GooseInk.muted)
                        Spacer()
                        Button("结束预览", action: model.dismissToast)
                            .buttonStyle(DeskButton(fill: vivid ? GooseInk.card : GooseInk.mint,
                                                    size: actionSize, height: actionHeight))
                    }
                } else {
                    controls
                }
            }
            .padding(.horizontal, compact ? 15 : 28 * scale)
            .padding(.vertical, compact ? 10 : 21 * scale)
        }
        .frame(width: layout.width)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(GooseInk.ink)
        .deskCard(fill: GooseInk.paper, radius: compact ? 16 : 24, line: compact ? 2 : 3, shadow: compact ? 3 : 6)
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        let cue = model.reason.guidance
        return HStack(spacing: compact ? 12 : 23) {
            DeskGoose().frame(width: compact ? 75 : 162, height: compact ? 75 : 162)
                .rotationEffect(.degrees(-5))
            VStack(alignment: .leading, spacing: compact ? 3 : 7) {
                HStack(spacing: 7) {
                    Text(model.simulated ? "静音预览" : "大鹅提醒")
                        .font(.system(size: compact ? 10.5 : 14, weight: .bold))
                        .foregroundStyle(GooseInk.paper)
                        .padding(.horizontal, compact ? 8 : 12).padding(.vertical, compact ? 2 : 4)
                        .background(GooseInk.ink, in: Capsule()).fixedSize()
                    if compact && !model.simulated && !model.subtitle.isEmpty {
                        Text(model.subtitle).lineLimit(1).font(.system(size: 11, weight: .medium))
                            .minimumScaleFactor(1).help(model.subtitle)
                    }
                }
                Text(cue.title).font(.system(size: compact ? 22 : 40, weight: .black))
                Text(cue.detail).font(.system(size: compact ? 12 : 16, weight: .semibold))
            }
            .lineLimit(1).minimumScaleFactor(0.76)
            Spacer(minLength: 0)
        }
        .padding(.leading, compact ? 14 : 25)
        .padding(.trailing, compact ? 34 : 49)
        .padding(.vertical, compact ? 8 : 19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DeskDots()).background(GooseInk.softGold)
    }

    private var closeButton: some View {
        let side: CGFloat = compact ? 27 : 34 * min(scale, 1.35)
        return Button(action: model.dismissToast) {
            Image(systemName: "xmark")
                .font(.system(size: side * 0.43, weight: .bold))
                .frame(width: side, height: side)
                .background(GooseInk.paper, in: Circle())
                .overlay(Circle().strokeBorder(GooseInk.ink, lineWidth: 1.5))
        }
        .buttonStyle(.plain).accessibilityLabel(model.simulated ? "结束预览" : "关闭本次提醒")
        .padding(compact ? 10 : 16)
    }

    private var recovery: some View {
        VStack(spacing: compact ? 5 : 9) {
            HStack {
                Text(feedback.hint)
                Spacer()
                Text(String(format: "%.1f / 2 秒", floor(feedback.seconds * 10) / 10))
                    .monospacedDigit().foregroundStyle(vivid && !feedback.holding ? GooseInk.warning : GooseInk.green)
            }
            .font(.system(size: compact ? 13 : (vivid ? 21 * scale : 16), weight: .bold))
            DeskTrack(value: feedback.seconds / 2, height: compact ? 10 : (vivid ? 19 * scale : 16))
        }
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        VStack(spacing: compact ? 5 : 13) {
            HStack(spacing: compact ? 6 : 10) {
                Button(compact ? "跳过这次" : "跳过这次  Esc", action: model.dismissToast)
                    .buttonStyle(DeskButton(fill: vivid ? GooseInk.card : GooseInk.mint,
                                            size: actionSize, expand: true, height: actionHeight))
                Button("休战 30 分钟", action: model.truceFromReminder)
                Button("重新校准", action: model.correct)
                    .help("打开工位页，准备好再采集")
            }
            .buttonStyle(DeskButton(size: actionSize, expand: true, height: actionHeight))
            HStack {
                if model.confirmingBreak {
                    Text("暂停监测 5 分钟").foregroundStyle(GooseInk.muted)
                    Spacer()
                    Button("取消", action: model.cancelBreakPurchase)
                    Button("确认花 10 XP", action: model.bribeGoose)
                        .foregroundStyle(GooseInk.warning).fontWeight(.heavy)
                } else {
                    Text(model.reminderError.isEmpty ? "可用 \(xp) XP" : model.reminderError)
                        .foregroundStyle(model.reminderError.isEmpty ? GooseInk.muted : GooseInk.warning)
                    Spacer()
                    Button(xp < 10 ? "小休 5 分钟 · 不足 10 XP" : "小休 5 分钟 · 花 10 XP ›", action: model.bribeGoose)
                        .foregroundStyle(xp < 10 ? GooseInk.muted : GooseInk.green).fontWeight(.bold)
                        .disabled(xp < 10)
                }
            }
            .buttonStyle(.plain).padding(.vertical, 4)
            .font(.system(size: compact ? 12 : 13 * min(scale, 1.35), weight: .medium))
        }
    }
}
