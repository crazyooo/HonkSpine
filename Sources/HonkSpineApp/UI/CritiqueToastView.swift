import HonkSpineCore
import SwiftUI

struct CritiqueToastView: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        ReminderCard(model: model, compact: true)
            .frame(width: 408, height: 248)
    }
}

struct FullScreenCritiqueView: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 8/255, green: 34/255, blue: 29/255).opacity(0.78).ignoresSafeArea()
                ReminderCard(model: model, compact: geo.size.width < 610 || geo.size.height < 490)
                    .overlay(alignment: .bottom) {
                        if !model.simulated && !model.subtitle.isEmpty && geo.size.height >= 520 {
                            Text(model.subtitle)
                                .lineLimit(1).font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(GooseInk.paper).padding(.horizontal, 16).padding(.vertical, 7)
                                .background(GooseInk.ink, in: Capsule()).offset(y: 52)
                        }
                    }
                    .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ReminderCard: View {
    @ObservedObject var model: AppCoordinator
    let compact: Bool

    private var xp: Int { model.snapshot?.totalXP ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(GooseInk.ink).frame(height: 2)
            VStack(spacing: compact ? 9 : 20) {
                if let start = model.previewStarted {
                    TimelineView(.periodic(from: start, by: 0.05)) { context in
                        recovery(seconds: max(0, min(2, context.date.timeIntervalSince(start) - 4.5)))
                    }
                    HStack {
                        Text("模拟恢复，不扣分")
                            .font(.system(size: compact ? 12 : 14, weight: .medium))
                            .foregroundStyle(GooseInk.muted)
                        Spacer()
                        Button("结束预览", action: model.dismissToast)
                            .buttonStyle(DeskButton(fill: GooseInk.mint, size: compact ? 12 : 14, height: compact ? 30 : 40))
                    }
                } else {
                    recovery(seconds: model.recoveryProgress * 2)
                    controls
                }
            }
            .padding(.horizontal, compact ? 15 : 28)
            .padding(.vertical, compact ? 10 : 21)
        }
        .frame(maxWidth: compact ? 392 : 570)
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
        .overlay(alignment: .topTrailing) {
            Button(action: model.dismissToast) {
                Image(systemName: "xmark")
                    .font(.system(size: compact ? 11 : 15, weight: .bold))
                    .frame(width: compact ? 27 : 34, height: compact ? 27 : 34)
                    .background(GooseInk.paper, in: Circle())
                    .overlay(Circle().strokeBorder(GooseInk.ink, lineWidth: 1.5))
            }
            .buttonStyle(.plain).accessibilityLabel("关闭本次提醒")
            .padding(compact ? 10 : 16)
        }
    }

    private func recovery(seconds: Double) -> some View {
        VStack(spacing: compact ? 5 : 9) {
            HStack {
                Text(seconds >= 2 ? "坐直了，继续保持！" : seconds > 0 ? "很好，保持一下…" : "坐直保持 2 秒，自动解除")
                Spacer()
                Text(String(format: "%.1f / 2 秒", seconds))
                    .monospacedDigit().foregroundStyle(GooseInk.green)
            }
            .font(.system(size: compact ? 12 : 16, weight: .bold))
            DeskTrack(value: seconds / 2, height: compact ? 10 : 16)
        }
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        VStack(spacing: compact ? 5 : 13) {
            HStack(spacing: compact ? 6 : 10) {
                Button(compact ? "跳过这次" : "跳过这次  Esc", action: model.dismissToast)
                    .buttonStyle(DeskButton(fill: GooseInk.mint, size: compact ? 11.5 : 14, expand: true, height: compact ? 30 : 41))
                Button("休战 30 分钟", action: model.truceFromReminder)
                Button("重新校准", action: model.correct)
                    .help("打开工位页，准备好再采集")
            }
            .buttonStyle(DeskButton(size: compact ? 11.5 : 14, expand: true, height: compact ? 30 : 41))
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
            .font(.system(size: compact ? 12 : 13, weight: .medium))
        }
    }
}
