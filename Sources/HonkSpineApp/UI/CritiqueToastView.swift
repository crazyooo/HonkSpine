import SwiftUI

struct CritiqueToastView: View {
    @ObservedObject var model: AppCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.36))
                Text("大鹅暴击 · \(model.reason.rawValue)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.42))
                Spacer()
                if model.simulated {
                    Text("演示").font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Text(model.subtitle)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button(action: model.correct) {
                    Text("我现在很直")
                        .font(.system(size: 11.5, weight: .bold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color(red: 0.22, green: 0.86, blue: 0.54), in: Capsule())
                        .foregroundStyle(.black.opacity(0.9))
                }
                .buttonStyle(.plain)

                Button {
                    model.dismissToast()
                    if model.truceUntil == nil { model.toggleTruce() }
                } label: {
                    Text("休战 30m")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white.opacity(0.9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.95), in: RoundedRectangle(cornerRadius: 15))
        .overlay(
            RoundedRectangle(cornerRadius: 15)
                .stroke(Color(red: 0.98, green: 0.36, blue: 0.34).opacity(0.75), lineWidth: 1.6)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)
        .preferredColorScheme(.dark)
    }
}

struct FullScreenCritiqueView: View {
    @ObservedObject var model: AppCoordinator
    private static let critGoose: NSImage? = {
        Bundle.main.url(forResource: "goose_crit", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 40.0)) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(model.shakenAt))
            let pulse = 0.5 + 0.5 * sin(elapsed * 9.0)
            // Strong initial screen shake that settles into tense vibration
            let amp: CGFloat = elapsed < 1.6 ? CGFloat(max(4.0, (1.6 - elapsed) * 18.0)) : 2.5
            let shakeX = sin(elapsed * 72.0) * amp
            let shakeY = cos(elapsed * 61.0) * amp * 0.65
            let gooseAngle = sin(elapsed * 45.0) * (elapsed < 1.6 ? 11.0 : 4.0)

            ZStack {
                // Dark crimson immersive backdrop
                Color.black.opacity(0.62)
                    .ignoresSafeArea()

                // Pulsing crimson vignette border around entire screen
                RadialGradient(
                    colors: [Color.clear, Color(red: 0.95, green: 0.12, blue: 0.16).opacity(0.28 + 0.28 * pulse)],
                    center: .center,
                    startRadius: 220,
                    endRadius: 820
                )
                .ignoresSafeArea()

                Rectangle()
                    .stroke(Color(red: 1.0, green: 0.20, blue: 0.22).opacity(0.55 + 0.45 * pulse), lineWidth: 14)
                    .ignoresSafeArea()

                // Top & bottom arcade danger banners
                VStack {
                    dangerStrip(pulse: pulse)
                    Spacer()
                    dangerStrip(pulse: pulse)
                }
                .ignoresSafeArea()

                // Center BOSS alert card
                VStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.22, blue: 0.24).opacity(0.22 + 0.18 * pulse))
                            .frame(width: 176, height: 176)
                        Circle()
                            .stroke(Color(red: 1.0, green: 0.36, blue: 0.30).opacity(0.85), lineWidth: 3)
                            .frame(width: 162, height: 162)
                            .scaleEffect(1.0 + 0.05 * pulse)
                        if let img = Self.critGoose {
                            Image(nsImage: img)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 142, height: 142)
                                .rotationEffect(.degrees(gooseAngle))
                        }
                    }

                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("脊柱暴击警报 · \(model.reason.rawValue)")
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .font(.system(size: 26, weight: .black, design: .rounded))
                        .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.34))

                        Text("「\(model.subtitle)」")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)

                        Text(model.simulated ? "演示模式（8 秒后自动关闭，或点击下方按钮立即退出）" : "立刻挺直腰板稳住 2 秒即可充能弹飞大鹅！")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color(red: 0.55, green: 0.94, blue: 0.72))
                            .padding(.top, 2)

                        // Live upright recovery charge bar
                        if !model.simulated {
                            VStack(spacing: 4) {
                                HStack {
                                    Text("⚡ 挺直充能解除进度").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                                    Spacer()
                                    Text("\(Int(model.recoveryProgress * 100))%")
                                        .font(.system(size: 11, weight: .black, design: .monospaced))
                                        .foregroundStyle(Color(red: 0.32, green: 0.96, blue: 0.62))
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.14))
                                        Capsule()
                                            .fill(LinearGradient(colors: [Color(red: 0.18, green: 0.85, blue: 0.54), Color(red: 0.45, green: 0.98, blue: 0.65)],
                                                                 startPoint: .leading, endPoint: .trailing))
                                            .frame(width: max(6, geo.size.width * CGFloat(model.recoveryProgress)))
                                            .animation(.easeOut(duration: 0.12), value: model.recoveryProgress)
                                    }
                                }
                                .frame(height: 10)
                            }
                            .frame(maxWidth: 360)
                            .padding(.top, 6)
                        }
                    }

                    HStack(spacing: 10) {
                        Button(action: model.correct) {
                            Label("我现在很直（解除并校准）", systemImage: "checkmark.shield.fill")
                                .font(.system(size: 13.5, weight: .bold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(
                                    LinearGradient(colors: [Color(red: 0.22, green: 0.92, blue: 0.56), Color(red: 0.14, green: 0.76, blue: 0.48)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    in: Capsule()
                                )
                                .foregroundStyle(.black.opacity(0.92))
                        }
                        .buttonStyle(.plain)

                        Button(action: model.bribeGoose) {
                            Label("花 10 XP 贿赂大鹅(5m)", systemImage: "dollarsign.circle.fill")
                                .font(.system(size: 13, weight: .bold))
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(Color(red: 0.98, green: 0.76, blue: 0.20).opacity(0.24), in: Capsule())
                                .overlay(Capsule().stroke(Color(red: 1.0, green: 0.80, blue: 0.26).opacity(0.75), lineWidth: 1.2))
                                .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.38))
                        }
                        .buttonStyle(.plain)

                        Button {
                            model.dismissToast()
                            if model.truceUntil == nil { model.toggleTruce() }
                        } label: {
                            Text("休战30m")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 13).padding(.vertical, 10)
                                .background(Color.white.opacity(0.14), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            model.dismissToast()
                        } label: {
                            Text("先放过我")
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 12).padding(.vertical, 10)
                                .background(Color.white.opacity(0.08), in: Capsule())
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 38).padding(.vertical, 32)
                .frame(maxWidth: 620)
                .background(Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.96), in: RoundedRectangle(cornerRadius: 24))
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(Color(red: 1.0, green: 0.26, blue: 0.26).opacity(0.75 + 0.25 * pulse), lineWidth: 2.5)
                )
                .shadow(color: Color(red: 1.0, green: 0.15, blue: 0.18).opacity(0.45), radius: 36, y: 10)
                .offset(x: shakeX, y: shakeY)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .preferredColorScheme(.dark)
        }
    }

    private func dangerStrip(pulse: Double) -> some View {
        HStack(spacing: 24) {
            ForEach(0..<6, id: \.self) { _ in
                Text("⚠ HONK ALERT · 挺直脊柱 ⚠")
                    .font(.system(size: 12, weight: .black, design: .monospaced))
                    .foregroundStyle(.black.opacity(0.88))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color(red: 1.0, green: 0.30, blue: 0.24).opacity(0.80 + 0.20 * pulse))
    }
}
