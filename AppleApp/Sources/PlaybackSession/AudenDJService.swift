import Foundation
import Observation
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Full Auden DJ service (adapted from `dev/auden/dj/`, GPLv3):
/// Moods, Themes, request parser, local/library planner, and Fish Audio TTS
/// with automatic on-screen text fallback when `FISH_API_KEY` is absent.
@MainActor @Observable
final class AudenDJService {
    static let shared = AudenDJService()

    enum DjMood: String, CaseIterable, Identifiable {
        case chill = "Chill"
        case workout = "Workout"
        case romantic = "Romantic"
        case melancholy = "Melancholy"
        case happy = "Happy"
        case sleep = "Sleep"
        case roadTrip = "Road Trip"
        case nostalgic = "Nostalgic"
        case latin = "Latin"
        case night = "Night"
        case coffee = "Coffee"
        case rainy = "Rainy"

        var id: String { rawValue }

        var keywords: [String] {
            switch self {
            case .chill: return ["chill", "lofi", "lo-fi", "ambient", "downtempo", "acoustic", "indie", "relax"]
            case .workout: return ["workout", "gym", "entreno", "metal", "trap", "hip hop", "rap", "edm", "hard"]
            case .romantic: return ["love", "amor", "romantic", "romántic", "ballad", "balada", "bolero", "r&b", "soul"]
            case .melancholy: return ["sad", "triste", "melanchol", "blues", "heartbreak", "desamor", "emo"]
            case .happy: return ["happy", "feliz", "summer", "verano", "tropical", "funk", "disco", "reggae"]
            case .sleep: return ["sleep", "dormir", "ambient", "lullaby", "piano", "meditation"]
            case .roadTrip: return ["road trip", "highway", "carretera", "viaje", "classic rock", "country"]
            case .nostalgic: return ["nostalg", "retro", "oldies", "classic", "vintage", "80s", "90s", "70s"]
            case .latin: return ["latin", "latino", "reggaeton", "salsa", "bachata", "cumbia", "corrido", "urbano"]
            case .night: return ["night", "noche", "midnight", "synthwave", "deep house", "chillwave"]
            case .coffee: return ["coffee", "café", "cafe", "jazz", "bossa", "lounge", "acoustic"]
            case .rainy: return ["rain", "lluvia", "rainy", "mellow", "shoegaze", "dream pop", "lofi"]
            }
        }
    }

    enum DjTheme: Equatable {
        case mood(DjMood)
        case artist(String)
        case favorites
        case fresh
        case mix
        case request(String)

        var label: String {
            switch self {
            case .mood(let m): return "\(m.rawValue) Mix"
            case .artist(let a): return "Spotlight: \(a)"
            case .favorites: return "Your Favorites"
            case .fresh: return "Fresh & Recent"
            case .mix: return "Auden Mix"
            case .request(let text): return text
            }
        }
    }

    private(set) var activeTheme: DjTheme = .mix
    private(set) var currentScript: String = ""
    private(set) var isSpeaking: Bool = false
    private(set) var isLoading: Bool = false
    private(set) var isActive: Bool = false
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

    // MARK: - Session & Planner

    func start(theme: DjTheme, controller: PlaybackController) async {
        isLoading = true
        isActive = true
        activeTheme = theme
        lastError = nil

        let entries = await planTracks(for: theme, controller: controller)
        isLoading = false

        if !entries.isEmpty {
            controller.play(entries, context: "Auden DJ · \(theme.label)", contextID: "auden-dj:\(theme.label)")
            if let first = entries.first {
                let second = entries.count > 1 ? entries[1] : nil
                await announce(track: first, nextTrack: second, theme: theme)
            }
        } else if let current = controller.current {
            let nextIdx = controller.playingIndex + 1
            let nextTrack = controller.queue.indices.contains(nextIdx) ? controller.queue[nextIdx] : nil
            await announce(track: current, nextTrack: nextTrack, theme: theme)
        } else {
            currentScript = "No local or queued tracks matched \(theme.label). Scan a folder or play a song first."
        }
    }

    func ask(prompt: String, controller: PlaybackController) async {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            await surpriseMe(controller: controller)
            return
        }
        let lower = trimmed.lowercased()
        if let mood = DjMood.allCases.first(where: { m in m.keywords.contains { lower.contains($0) } }) {
            await start(theme: .mood(mood), controller: controller)
        } else {
            await start(theme: .request(trimmed), controller: controller)
        }
    }

    func surpriseMe(controller: PlaybackController) async {
        let candidates = DjMood.allCases.filter { DjTheme.mood($0) != activeTheme }
        let picked = candidates.randomElement() ?? .chill
        await start(theme: .mood(picked), controller: controller)
    }

    func announce(track: QueueEntry, nextTrack: QueueEntry? = nil, theme: DjTheme? = nil) async {
        let label = (theme ?? activeTheme).label
        var script = "[\(label)] Up next: \(track.title) by \(track.artist)."
        if let nextTrack {
            script += " Coming after: \(nextTrack.title)."
        }
        currentScript = script
        lastError = nil

        let key = fishApiKey
        guard !key.isEmpty else {
            lastError = "Text-only mode (set FISH_API_KEY for Fish Audio voice)"
            return
        }

        isSpeaking = true
        defer { isSpeaking = false }
        do {
            var req = URLRequest(url: URL(string: "https://api.fish.audio/v1/tts")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["text": script, "format": "mp3"])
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

    func stopVoice() {
        audioPlayer?.stop()
        isSpeaking = false
    }

    private func planTracks(for theme: DjTheme, controller: PlaybackController) async -> [QueueEntry] {
        var pool: [QueueEntry] = LocalLibrary.shared.tracks.map(QueueEntry.from)
        let downloaded = DownloadStore.shared.items.map {
            QueueEntry.from(LocalTrack(
                path: $0.path, title: $0.title, artist: $0.artist, album: $0.album,
                durationSeconds: 0, artwork: $0.artwork, dateAdded: nil, dateModified: nil, artworkURL: $0.artworkURL
            ))
        }
        pool.append(contentsOf: downloaded)

        switch theme {
        case .mood(let mood):
            let matched = pool.filter { entry in
                let hay = "\(entry.title) \(entry.artist) \(entry.albumName ?? "")".lowercased()
                return mood.keywords.contains { hay.contains($0) }
            }
            let chosen = matched.isEmpty ? pool.shuffled() : matched.shuffled()
            return Array(chosen.prefix(15))
        case .artist(let name):
            let q = name.lowercased()
            return Array(pool.filter { $0.artist.lowercased().contains(q) }.shuffled().prefix(15))
        case .favorites, .fresh, .mix:
            if !pool.isEmpty { return Array(pool.shuffled().prefix(15)) }
            return controller.queue
        case .request(let text):
            let q = text.lowercased()
            let localHits = pool.filter {
                $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) || ($0.albumName?.lowercased().contains(q) ?? false)
            }
            if !localHits.isEmpty { return Array(localHits.prefix(15)) }
            return Array(pool.shuffled().prefix(10))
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
