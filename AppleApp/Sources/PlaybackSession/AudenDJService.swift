import Foundation
import Observation
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Full Auden DJ service (adapted from `dev/auden/dj/` and `dev/auden/dj/voice/`, GPLv3):
/// Moods, Themes, YouTube/local planner, pronunciation respelling, audio ducking,
/// Fish Audio TTS when `FISH_API_KEY` is set, and automatic `AVSpeechSynthesizer` fallback in Spanish.
@MainActor @Observable
final class AudenDJService: NSObject {
    static let shared = AudenDJService()

    enum DjMood: String, CaseIterable, Identifiable {
        case chill = "Chill"
        case workout = "Workout"
        case romantic = "Romántico"
        case melancholy = "Melancolía"
        case happy = "Feliz"
        case sleep = "Dormir"
        case roadTrip = "Carretera"
        case nostalgic = "Nostalgia"
        case latin = "Latino"
        case night = "Noche"
        case coffee = "Café"
        case rainy = "Lluvia"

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
            case .mood(let m): return "Mezcla \(m.rawValue)"
            case .artist(let a): return "Especial: \(a)"
            case .favorites: return "Tus favoritas"
            case .fresh: return "Reciente"
            case .mix: return "Mezcla del DJ"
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
    private let synthesizer = AVSpeechSynthesizer()
    private weak var duckedController: PlaybackController?
    private var savedVolume: Double?

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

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
            controller.play(entries, context: "Tu DJ · \(theme.label)", contextID: "auden-dj:\(theme.label)")
            if let first = entries.first {
                let second = entries.count > 1 ? entries[1] : nil
                await announce(track: first, nextTrack: second, theme: theme, controller: controller)
            }
        } else if let current = controller.current {
            let nextIdx = controller.playingIndex + 1
            let nextTrack = controller.queue.indices.contains(nextIdx) ? controller.queue[nextIdx] : nil
            await announce(track: current, nextTrack: nextTrack, theme: theme, controller: controller)
        } else {
            currentScript = "No se encontraron pistas para «\(theme.label)». Escanea una carpeta o busca música."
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

    func announce(track: QueueEntry, nextTrack: QueueEntry? = nil, theme: DjTheme? = nil, controller: PlaybackController? = nil) async {
        stopVoice()
        let label = (theme ?? activeTheme).label
        var script = "Ahora en \(label): \(track.title), de \(track.artist)."
        if let nextTrack {
            script += " Después seguimos con \(nextTrack.title)."
        }
        currentScript = script
        lastError = nil

        let spoken = DjPronunciation.prepare(script, names: [track.artist, nextTrack?.artist].compactMap { $0 })
        beginDucking(controller)

        let key = fishApiKey
        if !key.isEmpty, await speakWithFishAudio(text: spoken, apiKey: key) {
            return
        }
        speakWithSystemVoice(text: spoken)
    }

    func stopVoice() {
        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
        endDucking()
    }

    // MARK: - Voice Engines & Ducking

    private func speakWithFishAudio(text: String, apiKey: String) async -> Bool {
        isSpeaking = true
        do {
            var req = URLRequest(url: URL(string: "https://api.fish.audio/v1/tts")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "format": "mp3"])
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                isSpeaking = false
                return false
            }
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            audioPlayer = player
            return player.play()
        } catch {
            isSpeaking = false
            return false
        }
    }

    private func speakWithSystemVoice(text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "es-MX") ?? AVSpeechSynthesisVoice(language: "es-ES")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.98
        utterance.pitchMultiplier = 1.02
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    private func beginDucking(_ controller: PlaybackController?) {
        guard let controller else { return }
        if savedVolume == nil {
            savedVolume = controller.volume
        }
        duckedController = controller
        controller.volume = min(controller.volume, 0.22)
    }

    private func endDucking() {
        if let controller = duckedController, let prev = savedVolume {
            controller.volume = prev
        }
        duckedController = nil
        savedVolume = nil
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
            if !matched.isEmpty { return Array(matched.shuffled().prefix(15)) }
            if let yt = try? await InnertubeSearch.shared.searchPage("\(mood.rawValue) music mix", scope: "songs") {
                let ytEntries = yt.hits.compactMap { hit -> QueueEntry? in
                    guard let vid = hit.videoId else { return nil }
                    return QueueEntry.youtube(videoId: vid, title: hit.title, artist: hit.subtitle ?? "", thumbnailUrl: hit.thumbnailUrl)
                }
                if !ytEntries.isEmpty { return Array(ytEntries.prefix(15)) }
            }
            return Array(pool.shuffled().prefix(15))
        case .artist(let name):
            let q = name.lowercased()
            return Array(pool.filter { $0.artist.lowercased().contains(q) }.shuffled().prefix(15))
        case .favorites, .fresh, .mix:
            if !pool.isEmpty { return Array(pool.shuffled().prefix(15)) }
            return controller.queue
        case .request(let text):
            if let yt = try? await InnertubeSearch.shared.searchPage(text, scope: "songs") {
                let ytEntries = yt.hits.compactMap { hit -> QueueEntry? in
                    guard let vid = hit.videoId else { return nil }
                    return QueueEntry.youtube(videoId: vid, title: hit.title, artist: hit.subtitle ?? "", thumbnailUrl: hit.thumbnailUrl)
                }
                if !ytEntries.isEmpty { return Array(ytEntries.prefix(15)) }
            }
            let q = text.lowercased()
            let localHits = pool.filter {
                $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) || ($0.albumName?.lowercased().contains(q) ?? false)
            }
            return Array((localHits.isEmpty ? pool.shuffled() : localHits).prefix(15))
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

extension AudenDJService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isSpeaking = false
            self.endDucking()
        }
    }
}

extension AudenDJService: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.endDucking()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.endDucking()
        }
    }
}
