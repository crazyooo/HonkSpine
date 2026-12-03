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
