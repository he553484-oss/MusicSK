import Foundation
import Observation

/// Configurable download folder templates, concurrency, pause/resume, backoff,
/// and sidecar cover.jpg + .lrc writers (adapted from Auden DownloadAudit, GPLv3).
@MainActor @Observable
final class DownloadOrganizer {
    static let shared = DownloadOrganizer()

    private enum Keys {
        static let template = "auden.download.template"
        static let concurrency = "auden.download.concurrency"
        static let paused = "auden.download.paused"
    }

    var folderTemplate: String {
        didSet { UserDefaults.standard.set(folderTemplate, forKey: Keys.template) }
    }

    var maxConcurrency: Int {
        didSet { UserDefaults.standard.set(min(max(maxConcurrency, 1), 4), forKey: Keys.concurrency) }
    }

    var isPaused: Bool {
        didSet { UserDefaults.standard.set(isPaused, forKey: Keys.paused) }
    }

    private init() {
        self.folderTemplate = UserDefaults.standard.string(forKey: Keys.template) ?? "{artist}/{album}/{track} - {title}"
        let c = UserDefaults.standard.integer(forKey: Keys.concurrency)
        self.maxConcurrency = c == 0 ? 2 : min(max(c, 1), 4)
        self.isPaused = UserDefaults.standard.bool(forKey: Keys.paused)
    }

    func nextRetryDate(attempt: Int) -> Date {
        let seconds = min(pow(2.0, Double(max(0, attempt))) * 5.0, 300.0)
        return Date().addingTimeInterval(seconds)
    }

    func relativePath(artist: String, album: String, track: Int, title: String, ext: String) -> String {
        func clean(_ s: String, fallback: String) -> String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let safe = trimmed.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            return safe.isEmpty ? fallback : safe
        }
        let trackStr = track > 0 ? String(format: "%02d", track) : "00"
        let rendered = folderTemplate
            .replacingOccurrences(of: "{artist}", with: clean(artist, fallback: "Unknown Artist"))
            .replacingOccurrences(of: "{album}", with: clean(album, fallback: "Singles"))
            .replacingOccurrences(of: "{track}", with: trackStr)
            .replacingOccurrences(of: "{title}", with: clean(title, fallback: "Track"))
        return "\(rendered).\(ext)"
    }

    func writeSidecars(audioURL: URL, artworkData: Data?, lyricsText: String?) {
        let folder = audioURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let artworkData, !artworkData.isEmpty {
            let coverURL = folder.appendingPathComponent("cover.jpg")
            if !FileManager.default.fileExists(atPath: coverURL.path) {
                try? artworkData.write(to: coverURL, options: .atomic)
            }
        }
        if let lyricsText, !lyricsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lrcURL = audioURL.deletingPathExtension().appendingPathExtension("lrc")
            try? lyricsText.write(to: lrcURL, atomically: true, encoding: .utf8)
        }
    }
}
