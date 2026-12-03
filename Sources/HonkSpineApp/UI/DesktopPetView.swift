import SwiftUI
import HonkSpineCore

private struct GooseDrawing: View {
    let angry: Bool
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 100, y: size.height / 100)
            var body = Path()
            body.move(to: CGPoint(x: 6, y: 58))
            body.addQuadCurve(to: CGPoint(x: 57, y: 48), control: CGPoint(x: 60, y: 78))
            body.addQuadCurve(to: CGPoint(x: 72, y: 14), control: CGPoint(x: 53, y: 13))
            body.addQuadCurve(to: CGPoint(x: 83, y: 38), control: CGPoint(x: 94, y: 16))
            body.addQuadCurve(to: CGPoint(x: 77, y: 67), control: CGPoint(x: 74, y: 51))
            body.addQuadCurve(to: CGPoint(x: 6, y: 58), control: CGPoint(x: 58, y: 106))
            ctx.fill(body, with: .color(angry ? .pink.opacity(0.88) : .white))
            ctx.stroke(body, with: .color(.brown), lineWidth: 2)
            ctx.fill(Path(ellipseIn: CGRect(x: 80, y: 26, width: 17, height: 8)), with: .color(.orange))
            ctx.fill(Path(ellipseIn: CGRect(x: 76, y: 22, width: 4, height: 5)), with: .color(.black))
            for x in [28, 54] { ctx.fill(Path(ellipseIn: CGRect(x: x, y: 81, width: 15, height: 5)), with: .color(.orange)) }
        }
    }
}

struct DesktopPetView: View {
    @ObservedObject var model: AppCoordinator
    private static let sprites: [String: NSImage] = {
        var result: [String: NSImage] = [:]
        for key in ["good", "warn", "crit"] {
            if let url = Bundle.main.url(forResource: "goose_" + key, withExtension: "png") { result[key] = NSImage(contentsOf: url) }
        }
        return result
    }()
    var body: some View {
        let critical = model.state == .critical || model.simulated
        let warn = model.state == .warning && !critical
        let key = critical ? "crit" : warn ? "warn" : "good"
        TimelineView(.animation(minimumInterval: 1 / 16, paused: model.state.sleeping && !model.simulated)) { timeline in
            let since = timeline.date.timeIntervalSince(model.recoveredAt)
            let shake = timeline.date.timeIntervalSince(model.shakenAt)
            let breath = sin(timeline.date.timeIntervalSinceReferenceDate * 2)
            VStack(spacing: 0) {
                Text("已挺直 · 保住连击").font(.caption.bold()).padding(4)
                    .background(.regularMaterial, in: Capsule()).opacity(since < 2.4 ? 1 : 0)
                Group {
                    if let image = Self.sprites[key] { Image(nsImage: image).resizable().interpolation(.high) }
                    else { GooseDrawing(angry: critical || warn) }
                }
                .aspectRatio(1, contentMode: .fit).frame(height: 106)
                .rotationEffect(.degrees(warn ? (-7 + breath * 3) : 0))
                .scaleEffect(x: 1, y: 1 + breath * 0.022, anchor: .bottom)
                .offset(x: shake < 0.8 ? sin(shake * 65) * 5 : 0, y: since < 0.8 ? -abs(sin(since * 8)) * 9 : 0)
                .opacity(model.state.sleeping && !critical ? 0.60 : 1)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("大鹅督察，" + model.state.rawValue)
    }
}
