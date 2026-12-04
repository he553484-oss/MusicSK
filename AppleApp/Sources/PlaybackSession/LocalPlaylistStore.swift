import Foundation
import Observation

struct LocalPlaylistTrack: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var durationSeconds: Double
    var videoId: String?
    var localPath: String?
    var artworkURL: String?
}

struct LocalPlaylist: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var tracks: [LocalPlaylistTrack]

    var mosaicArtworkURLs: [String] {
        tracks.compactMap(\.artworkURL).filter { !$0.isEmpty }.prefix(4).map { $0 }
    }
}

@MainActor @Observable
final class LocalPlaylistStore {
    static let shared = LocalPlaylistStore()
    private(set) var playlists: [LocalPlaylist] = []

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("local_playlists.json")
    }

    private init() { load() }

    func create(title: String, tracks: [LocalPlaylistTrack] = []) -> LocalPlaylist {
        let now = Date()
        let pl = LocalPlaylist(
            id: UUID().uuidString,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Playlist" : title,
            createdAt: now,
            updatedAt: now,
            tracks: tracks
        )
        playlists.insert(pl, at: 0)
        save()
        return pl
    }

    func rename(id: String, title: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[idx].title = title
        playlists[idx].updatedAt = Date()
        save()
    }

    func delete(id: String) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func addTrack(_ track: LocalPlaylistTrack, to playlistId: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        playlists[idx].tracks.append(track)
        playlists[idx].updatedAt = Date()
        save()
    }

    func removeTracks(at offsets: IndexSet, from playlistId: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        for i in offsets.sorted(by: >) where playlists[idx].tracks.indices.contains(i) {
            playlists[idx].tracks.remove(at: i)
        }
        playlists[idx].updatedAt = Date()
        save()
    }

    func moveTracks(from source: IndexSet, to destination: Int, in playlistId: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        var items = playlists[idx].tracks
        let moving = source.sorted().map { items[$0] }
        for i in source.sorted(by: >) { items.remove(at: i) }
        let target = min(max(0, destination - source.filter { $0 < destination }.count), items.count)
        items.insert(contentsOf: moving, at: target)
        playlists[idx].tracks = items
        playlists[idx].updatedAt = Date()
        save()
    }

    // MARK: - Import / Export (M3U8, XSPF, JSON)

    func exportM3U8(_ playlist: LocalPlaylist) -> String {
        var lines = ["#EXTM3U", "#PLAYLIST:\(playlist.title)"]
        for t in playlist.tracks {
            let secs = Int(t.durationSeconds.rounded())
            lines.append("#EXTINF:\(secs),\(t.artist) - \(t.title)")
            lines.append(t.localPath ?? (t.videoId.map { "https://music.youtube.com/watch?v=\($0)" } ?? t.title))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func exportXSPF(_ playlist: LocalPlaylist) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<playlist version=\"1\" xmlns=\"http://xspf.org/ns/0/\">\n  <title>\(esc(playlist.title))</title>\n  <trackList>\n"
        for t in playlist.tracks {
            out += "    <track>\n      <title>\(esc(t.title))</title>\n      <creator>\(esc(t.artist))</creator>\n      <album>\(esc(t.album))</album>\n      <duration>\(Int(t.durationSeconds * 1000))</duration>\n"
            if let loc = t.localPath ?? t.videoId.map({ "https://music.youtube.com/watch?v=\($0)" }) {
                out += "      <location>\(esc(loc))</location>\n"
            }
            out += "    </track>\n"
        }
        out += "  </trackList>\n</playlist>\n"
        return out
    }

    func exportJSON(_ playlist: LocalPlaylist) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(playlist)
    }

    func importPlaylist(data: Data, filename: String) -> LocalPlaylist? {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        let baseTitle = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        switch ext {
        case "json":
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode(LocalPlaylist.self, from: data) {
                return create(title: decoded.title, tracks: decoded.tracks)
            }
        case "m3u", "m3u8":
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            var tracks: [LocalPlaylistTrack] = []
            var pendingTitle = ""
            var pendingArtist = ""
            var pendingDuration: Double = 0
            for rawLine in text.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                if line.hasPrefix("#EXTINF:") {
                    let payload = String(line.dropFirst(8))
                    let parts = payload.split(separator: ",", maxSplits: 1)
                    if let d = parts.first, let secs = Double(d) { pendingDuration = max(0, secs) }
                    if parts.count > 1 {
                        let meta = String(parts[1])
                        let dash = meta.components(separatedBy: " - ")
                        if dash.count >= 2 {
                            pendingArtist = dash[0].trimmingCharacters(in: .whitespaces)
                            pendingTitle = dash.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
                        } else {
                            pendingTitle = meta
                        }
                    }
                } else if !line.hasPrefix("#") {
                    let isPath = line.hasPrefix("/") || line.hasPrefix("file://")
                    let videoId = URLComponents(string: line)?.queryItems?.first(where: { $0.name == "v" })?.value
                    let title = pendingTitle.isEmpty ? URL(fileURLWithPath: line).deletingPathExtension().lastPathComponent : pendingTitle
                    tracks.append(LocalPlaylistTrack(
                        id: UUID().uuidString,
                        title: title,
                        artist: pendingArtist.isEmpty ? "Unknown Artist" : pendingArtist,
                        album: "",
                        durationSeconds: pendingDuration,
                        videoId: videoId,
                        localPath: isPath ? line : nil,
                        artworkURL: nil
                    ))
                    pendingTitle = ""; pendingArtist = ""; pendingDuration = 0
                }
            }
            if !tracks.isEmpty { return create(title: baseTitle, tracks: tracks) }
        case "xspf":
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            let tracks = parseSimpleXSPFTracks(text)
            if !tracks.isEmpty { return create(title: baseTitle, tracks: tracks) }
        default:
            break
        }
        return nil
    }

    private func parseSimpleXSPFTracks(_ xml: String) -> [LocalPlaylistTrack] {
        func tag(_ name: String, in block: String) -> String {
            guard let start = block.range(of: "<\(name)>"),
                  let end = block.range(of: "</\(name)>", range: start.upperBound..<block.endIndex) else { return "" }
            return String(block[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return xml.components(separatedBy: "<track>").dropFirst().compactMap { raw in
            let block = raw.components(separatedBy: "</track>").first ?? raw
            let title = tag("title", in: block)
            guard !title.isEmpty else { return nil }
            let artist = tag("creator", in: block)
            let album = tag("album", in: block)
            let ms = Double(tag("duration", in: block)) ?? 0
            let loc = tag("location", in: block)
            let videoId = URLComponents(string: loc)?.queryItems?.first(where: { $0.name == "v" })?.value
            let localPath = loc.hasPrefix("/") ? loc : nil
            return LocalPlaylistTrack(
                id: UUID().uuidString,
                title: title,
                artist: artist.isEmpty ? "Unknown Artist" : artist,
                album: album,
                durationSeconds: ms / 1000.0,
                videoId: videoId,
                localPath: localPath,
                artworkURL: nil
            )
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([LocalPlaylist].self, from: data) {
            playlists = decoded
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(playlists) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
