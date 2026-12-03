import SwiftUI

struct CritiqueToastView: View {
    @ObservedObject var model: AppCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(model.reason.rawValue, systemImage: "exclamationmark.bubble.fill").font(.headline).foregroundStyle(.orange)
            Text(model.subtitle).font(.body).lineLimit(2)
            Spacer(minLength: 0)
            HStack {
                Button("我现在很直", action: model.correct)
                Button("休战 30m") { model.dismissToast(); if model.truceUntil == nil { model.toggleTruce() } }
            }.controlSize(.small)
        }
        .padding(13).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
