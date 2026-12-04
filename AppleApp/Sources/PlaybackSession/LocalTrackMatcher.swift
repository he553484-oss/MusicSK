import Foundation
import Observation

/// Links streaming tracks to local files ("Identify what I already have") and
/// splits multi-artist credit strings (adapted from Auden ArtistNameIndex & LocalLinks, GPLv3).
@MainActor @Observable
final class LocalTrackMatcher {
    static let shared = LocalTrackMatcher()
    private(set) var links: [String: String] = [:] // videoId -> localPath

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("local_links.json")
    }

    private init() { load() }

    nonisolated static func splitArtists(_ raw: String) -> [String] {
        let separators = [", ", " & ", " feat. ", " feat ", " ft. ", " ft ", "; ", " / ", " × "]
        var parts = [raw]
        for sep in separators {
            parts = parts.flatMap {
                $0.components(separatedBy: sep)
            }
        }
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func bind(videoId: String, localPath: String) {
        links[videoId] = localPath
        save()
    }

    func unlink(videoId: String) {
        links.removeValue(forKey: videoId)
        save()
    }

    func matchLocalTrack(videoId: String?, title: String, artist: String, in tracks: [LocalTrack]) -> LocalTrack? {
        if let videoId, let boundPath = links[videoId],
           let exact = tracks.first(where: { $0.path == boundPath }) {
            return exact
        }
        let normTitle = normalize(title)
        let artists = Set(Self.splitArtists(artist).map(normalize))
        return tracks.first { local in
            guard normalize(local.title) == normTitle else { return false }
            let localArtists = Set(Self.splitArtists(local.artist).map(normalize))
            return !artists.isDisjoint(with: localArtists)
        }
    }

    private func normalize(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        links = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(links) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
