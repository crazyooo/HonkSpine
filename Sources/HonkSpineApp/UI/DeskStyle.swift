import SwiftUI

extension GooseInk {
    static let muted = Color(red: 72 / 255, green: 100 / 255, blue: 91 / 255)
    static let green = Color(red: 18 / 255, green: 102 / 255, blue: 77 / 255)
    static let softMint = Color(red: 225 / 255, green: 244 / 255, blue: 233 / 255)
    static let softGold = Color(red: 1, green: 203 / 255, blue: 101 / 255)
    static let warning = Color(red: 159 / 255, green: 50 / 255, blue: 25 / 255)
    static let card = Color(red: 1, green: 254 / 255, blue: 249 / 255)
}

struct DeskDots: View {
    var body: some View {
        Canvas { context, size in
            var dots = Path()
            for y in stride(from: 6.0, to: size.height, by: 12) {
                for x in stride(from: 6.0, to: size.width, by: 12) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 2.4, height: 2.4))
                }
            }
            context.fill(dots, with: .color(GooseInk.ink.opacity(0.12)))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct DeskGoose: View {
    var body: some View {
        if let image = GooseInk.mascot {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit().accessibilityHidden(true)
        } else {
            LiveEyedGooseCanvas()
        }
    }
}

struct DeskButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var fill = GooseInk.card
    var size: CGFloat = 13
    var raised = false
    var expand = false
    var height: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return configuration.label
            .font(.system(size: size, weight: .bold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(fill == GooseInk.ink ? GooseInk.paper : GooseInk.ink)
            .padding(.horizontal, size < 12 ? 7 : 11)
            .frame(maxWidth: expand ? .infinity : nil, minHeight: height)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(GooseInk.ink, lineWidth: raised ? 2 : 1.4))
            .background(shape.fill(GooseInk.ink).offset(x: 2, y: 2)
                .opacity(raised && !configuration.isPressed ? 1 : 0))
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.48)
            .offset(y: configuration.isPressed ? 1 : 0)
    }
}

struct DeskTrack: View {
    let value: Double
    var color = GooseInk.mint
    var height: CGFloat = 12
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(GooseInk.card)
                Capsule().fill(color)
                    .frame(width: max(0, min(1, value)) * geo.size.width)
            }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(GooseInk.ink, lineWidth: height > 10 ? 1.8 : 1.2))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

extension View {
    func deskCard(fill: Color = GooseInk.card, radius: CGFloat = 16, line: CGFloat = 2, shadow: CGFloat = 3) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(fill).clipShape(shape)
            .overlay(shape.strokeBorder(GooseInk.ink, lineWidth: line))
            .background(shape.fill(GooseInk.ink).offset(x: shadow, y: shadow))
    }
}

extension View {
    func deskTitle() -> some View {
        font(.system(size: 16, weight: .heavy)).foregroundStyle(GooseInk.ink)
    }

    func deskDetail() -> some View {
        font(.system(size: 12, weight: .medium)).foregroundStyle(GooseInk.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    func deskLink() -> some View {
        buttonStyle(.plain).font(.system(size: 13, weight: .bold)).foregroundStyle(GooseInk.green)
    }
}

func deskClock(_ seconds: Int) -> String {
    String(format: "%02d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
}
