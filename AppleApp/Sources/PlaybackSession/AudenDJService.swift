import Foundation
import Observation
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Auden DJ service: generates concise host intros and optionally synthesizes
/// voice via Fish Audio when FISH_API_KEY is configured; falls back to text-only.
@MainActor @Observable
final class AudenDJService {
    static let shared = AudenDJService()

    private(set) var currentScript: String = ""
    private(set) var isSpeaking: Bool = false
    private(set) var lastError: String? = nil
    private var audioPlayer: AVAudioPlayer?

    private init() {}

    var hasFishApiKey: Bool { !fishApiKey.isEmpty }

    private var fishApiKey: String {
        if let env = ProcessInfo.processInfo.environment["FISH_API_KEY"], !env.isEmpty {
            return env
        }
        return Self.readKeyFromLocalEnvFiles() ?? ""
    }

    func announce(track: QueueEntry, nextTrack: QueueEntry? = nil) async {
        var script = "Up next: \(track.title) by \(track.artist)."
        if let nextTrack {
            script += " Coming after: \(nextTrack.title)."
        }
        currentScript = script
        lastError = nil

        let key = fishApiKey
        guard !key.isEmpty else { return } // Text-only fallback

        isSpeaking = true
        defer { isSpeaking = false }
        do {
            var req = URLRequest(url: URL(string: "https://api.fish.audio/v1/tts")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = ["text": script, "format": "mp3"]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                lastError = "Fish Audio unavailable; showing text."
                return
            }
            let player = try AVAudioPlayer(data: data)
            audioPlayer = player
            player.play()
        } catch {
            lastError = "Fish Audio error; showing text."
        }
    }

    private static func readKeyFromLocalEnvFiles() -> String? {
        let docs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let candidates = [docs?.appendingPathComponent(".env"), docs?.appendingPathComponent("local.properties")].compactMap { $0 }
        for url in candidates {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("FISH_API_KEY=") {
                    let val = String(trimmed.dropFirst("FISH_API_KEY=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    if !val.isEmpty { return val }
                }
            }
        }
        return nil
    }
}
