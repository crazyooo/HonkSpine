import CoreImage.CIFilterBuiltins
import HonkSpineCore
import SwiftUI

enum GooseInk {
    static let paper = Color(red: 1.0, green: 250 / 255, blue: 240 / 255)
    static let ink = Color(red: 20 / 255, green: 46 / 255, blue: 41 / 255)
    static let mint = Color(red: 84 / 255, green: 229 / 255, blue: 173 / 255)
    static let gold = Color(red: 1.0, green: 182 / 255, blue: 62 / 255)

    static let mascot: NSImage? = {
        Bundle.main.url(forResource: "goose", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }()
}

private struct Spark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: CGPoint(x: rect.midX, y: 0))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY), control: center)
        p.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY), control: center)
        p.addQuadCurve(to: CGPoint(x: 0, y: rect.midY), control: center)
        p.addQuadCurve(to: CGPoint(x: rect.midX, y: 0), control: center)
        return p
    }
}

enum PosterContent {
    case daily(DailyCard)
    case room(RoomInvitation)

    var link: String {
        switch self {
        case .daily(let card): return card.link
        case .room(let room): return room.link
        }
    }

    var report: DailyCard? {
        if case .daily(let card) = self { return card }
        return nil
    }
}

/// Render the same immutable snapshot for preview, clipboard, native share and disk.
struct DailyPoster: View {
    let card: PosterContent
    let mascot: NSImage?
    let code: CGImage

    @MainActor
    static func render(_ card: PosterContent, mascot: NSImage? = GooseInk.mascot) -> CGImage? {
        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data(card.link.utf8)
        qr.correctionLevel = "M"
        guard let output = qr.outputImage else { return nil }
        // Whole modules at export resolution, with at least four modules of white space.
        let scale = floor(312 / (output.extent.width + 8))
        let image = output.transformed(by: .init(scaleX: scale, y: scale))
        guard let code = CIContext().createCGImage(image, from: image.extent) else { return nil }
        let renderer = ImageRenderer(content: DailyPoster(card: card, mascot: mascot, code: code))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.cgImage
    }

    private func stat(_ label: String, value: Int) -> some View {
        VStack(spacing: 2) {
            Text(String(value)).font(.system(size: 22, weight: .black, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 11, weight: .semibold))
        }
        .frame(maxWidth: .infinity)
    }

    private var highlight: some View {
        ZStack(alignment: .topLeading) {
            GooseInk.mint
            Canvas { context, size in
                for row in 0..<25 {
                    for col in 0..<40 {
                        let x = CGFloat(col) * 8 + 5, y = CGFloat(row) * 8 + 4
                        let r = max(0, min(1.8, (x - y) * 0.009))
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                                     with: .color(GooseInk.ink.opacity(0.15)))
                    }
                }
            }
            Spark().fill(GooseInk.paper).frame(width: 21, height: 34).offset(x: 152, y: 13)
            Spark().fill(GooseInk.ink).frame(width: 11, height: 16).offset(x: 175, y: 35)
            if let mascot {
                Image(nsImage: mascot)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 169, height: 169)
                    .offset(x: 145, y: 13)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(card.report?.badge.title ?? "好友挑战")
                    .font(.system(size: 20, weight: .black))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(GooseInk.gold, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(GooseInk.ink, lineWidth: 2))
                    .background(RoundedRectangle(cornerRadius: 8).fill(GooseInk.ink).offset(x: 3, y: 3))
                    .rotationEffect(.degrees(-5))
                Spacer()
                Text(card.report == nil ? "比谁先坐直" : "最长挺直连击").font(.system(size: 13, weight: .bold))
                Text(card.report?.duration ?? "05:00")
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .monospacedDigit().tracking(-2).lineLimit(1).minimumScaleFactor(0.68)
                    .frame(width: 135, alignment: .leading)
                Text("分  /  秒").font(.system(size: 11, weight: .bold))
            }
            .padding(.leading, 15).padding(.vertical, 20)
        }
        .frame(height: 188)
        .clipped()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("HONKSPINE").font(.system(size: 16, weight: .black, design: .rounded)).italic()
                Text("大鹅督察").font(.system(size: 12, weight: .heavy))
                Spacer()
                Text(card.report?.dateLabel ?? "好友房邀请函").font(.system(size: 12, weight: .bold, design: .monospaced))
            }
            .padding(.horizontal, 21).frame(height: 52)

            VStack(spacing: 0) {
                highlight
                GooseInk.ink.frame(height: 2)
                Group {
                    switch card {
                    case .daily(let report):
                        HStack(spacing: 0) {
                            stat("今日 XP", value: report.xp)
                            GooseInk.ink.frame(width: 1.5, height: 29)
                            stat("极限招架", value: report.parries)
                            GooseInk.ink.frame(width: 1.5, height: 29)
                            stat("挨嘎次数", value: report.critiques)
                        }
                    case .room(let room):
                        HStack(spacing: 12) {
                            Text("房码").font(.system(size: 15, weight: .bold))
                            Text(room.code).font(.system(size: 25, weight: .heavy, design: .monospaced))
                                .lineLimit(1).minimumScaleFactor(0.58)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 4).frame(height: 68)
                .background(GooseInk.paper)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(GooseInk.ink, lineWidth: 2.5))
            .background(RoundedRectangle(cornerRadius: 16).fill(GooseInk.ink).offset(x: 3, y: 4))
            .padding(.horizontal, 21)

            Path { p in
                p.move(to: .zero)
                p.addLine(to: CGPoint(x: 318, y: 0))
            }
            .stroke(GooseInk.ink.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
            .frame(width: 318, height: 1).padding(.top, 23).padding(.bottom, 14)

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(card.report == nil ? "一起玩吗？" : "换你啦！").font(.system(size: 26, weight: .black))
                    Text(card.report?.badge.line ?? "打开大鹅督察，进房比一局。").font(.system(size: 12, weight: .semibold))
                    Text(card.report == nil ? "扫码查看好友房  →" : "扫码看战报，挑战大鹅  →")
                        .font(.system(size: 11.5, weight: .heavy))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(GooseInk.gold, in: Capsule())
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Image(decorative: code, scale: 3)
                    .interpolation(.none)
                    .frame(width: 104, height: 104)
                    .background(.white, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(GooseInk.ink, lineWidth: 1.5))
            }
            .padding(.horizontal, 21)
            Spacer(minLength: 0)
        }
        .foregroundStyle(GooseInk.ink)
        .frame(width: 360, height: 480)
        .background(GooseInk.paper)
        .environment(\.colorScheme, .light)
    }
}
