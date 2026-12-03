import AVFoundation
import Foundation

final class SoundFeedbackPlayer {
    let packs: URL
    private let resources = Bundle.main.resourceURL
    private var history: [String: [URL]] = [:]
    private var players: [AVAudioPlayer] = []
    private var bufferedUntil = Date.distantPast
    var active: Bool { players.contains(where: \.isPlaying) || Date() < bufferedUntil }

    init(root: URL) {
        packs = root.appendingPathComponent("VoicePacks")
    }

    func prepare() throws {
        for kind in ["crit", "praise"] {
            try FileManager.default.createDirectory(at: packs.appendingPathComponent(kind), withIntermediateDirectories: true)
        }
    }

    func stop() {
        let wasPlaying = players.contains(where: \.isPlaying)
        players.forEach { $0.stop() }
        players.removeAll()
        if wasPlaying { bufferedUntil = Date().addingTimeInterval(1) }
    }

    func effect(_ name: String) {
        if let url = resources?.appendingPathComponent("sfx/\(name).wav") { play(url) }
    }

    func feedback(_ kind: String, audible: Bool) -> String {
        func clips(_ folder: URL?) -> [URL] {
            guard let folder else { return [] }
            return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .filter { ["wav", "m4a", "mp3"].contains($0.pathExtension.lowercased()) }
        }
        var choices = clips(packs.appendingPathComponent(kind))
        if choices.isEmpty { choices = clips(resources?.appendingPathComponent(kind)) }
        let recent = history[kind] ?? []
        let unused = choices.filter { !recent.contains($0) }
        let chosen = unused.randomElement() ?? recent.first(where: choices.contains)
        if audible {
            effect(kind == "crit" ? "honk" : "parry")
            if let chosen { play(chosen) }
        }
        guard let chosen else { return kind == "crit" ? "抬头，让脖子歇一会儿。" : "已挺直 · 保住连击" }
        history[kind] = recent.filter { $0 != chosen && choices.contains($0) } + [chosen]
        return chosen.deletingPathExtension().lastPathComponent
    }

    private func play(_ url: URL) {
        players.removeAll { !$0.isPlaying }
        guard let player = try? AVAudioPlayer(contentsOf: url), player.play() else { return }
        players.append(player)
        bufferedUntil = max(bufferedUntil, Date().addingTimeInterval(player.duration + 1))
    }
}
