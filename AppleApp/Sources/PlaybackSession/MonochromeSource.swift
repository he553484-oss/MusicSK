import Foundation
import Observation

/// Lossless / Hi-Res audio provider adapted from Auden's `MonochromeSource.kt` (GPLv3).
/// Talks to a user-configured Monochrome server (`/search/tracks?q=` and `/track/{id}`).
@MainActor @Observable
final class MonochromeSource {
    static let shared = MonochromeSource()

    struct Track: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let artist: String
        let artworkURL: String?
        let durationSeconds: Int?
        let isExplicit: Bool
    }

    struct StreamHit: Sendable {
        let url: String
        let headers: [String: String]
        let lossless: Bool
        let codec: String
        let kbps: Int
        let durationSeconds: Double?
    }

    private enum Keys {
        static let serverURL = "auden.monochrome.server_url"
        static let enabled = "auden.monochrome.enabled"
    }

    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: Keys.serverURL) }
    }

    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.enabled) }
    }

    private var durations: [String: Int] = [:]
    private var failures = 0
    private var quietUntil: Date = .distantPast
    private let userAgent = "Musicsk/1.8 (iOS)"

    var normalizedBaseURL: String? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.isEmpty ? nil : trimmed
    }

    var isAvailable: Bool { isEnabled && normalizedBaseURL != nil }

    private init() {
        self.serverURL = UserDefaults.standard.string(forKey: Keys.serverURL) ?? ""
        self.isEnabled = UserDefaults.standard.bool(forKey: Keys.enabled)
    }

    func health() async -> (ok: Bool, message: String) {
        guard let base = normalizedBaseURL,
              let url = URL(string: "\(base)/search/tracks?q=test&limit=1") else {
            return (false, "No Monochrome server URL configured")
        }
        do {
            let (code, _) = try await fetch(url: url)
            if (200...299).contains(code) {
                failures = 0
                quietUntil = .distantPast
                return (true, "Connected")
            }
            return (false, "Server answered HTTP \(code)")
        } catch {
            return (false, "Server unreachable")
        }
    }

    func search(query: String, limit: Int = 15) async -> [Track] {
        guard isAvailable, Date() >= quietUntil, let base = normalizedBaseURL,
              let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(base)/search/tracks?q=\(q)&limit=\(limit)") else {
            return []
        }
        do {
            let (code, data) = try await fetch(url: url)
            guard (200...299).contains(code) else {
                if code >= 500 { recordFailure() }
                return []
            }
            failures = 0
            quietUntil = .distantPast
            return parseTracks(data: data, limit: limit)
        } catch {
            recordFailure()
            return []
        }
    }

    func resolveStream(trackId: String) async -> StreamHit? {
        guard isAvailable, Date() >= quietUntil, let base = normalizedBaseURL,
              let encodedId = trackId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(base)/track/\(encodedId)") else {
            return nil
        }
        do {
            var req = URLRequest(url: url)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("bytes=0-15", forHTTPHeaderField: "Range")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                recordFailure()
                return nil
            }
            failures = 0
            quietUntil = .distantPast
            let isFlac = data.starts(with: [0x66, 0x4C, 0x61, 0x43]) // "fLaC"
            let durationSec = durations[trackId].map(Double.init)
            let totalBytes = parseTotalBytes(from: http)
            let kbps: Int
            if let totalBytes, let durationSec, durationSec > 0 {
                kbps = Int((Double(totalBytes) * 8.0 / 1000.0) / durationSec)
            } else {
                kbps = isFlac ? 900 : 256
            }
            return StreamHit(
                url: url.absoluteString,
                headers: ["User-Agent": userAgent],
                lossless: isFlac,
                codec: isFlac ? "flac" : "aac",
                kbps: kbps,
                durationSeconds: durationSec
            )
        } catch {
            recordFailure()
            return nil
        }
    }

    private func fetch(url: URL) async throws -> (Int, Data) {
        var attempt = 0
        while true {
            var req = URLRequest(url: url)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code != 429 || attempt >= 2 {
                return (code, data)
            }
            attempt += 1
            try await Task.sleep(for: .milliseconds(600 * attempt))
        }
    }

    private func parseTracks(data: Data, limit: Int) -> [Track] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let arr = root as? [[String: Any]] {
            rows = arr
        } else if let obj = root as? [String: Any],
                  let arr = (obj["tracks"] as? [[String: Any]]) ?? (obj["items"] as? [[String: Any]]) ?? (obj["data"] as? [[String: Any]]) {
            rows = arr
        } else {
            return []
        }
        return rows.prefix(limit).compactMap { row in
            let id = (row["id"] as? String) ?? (row["id"] as? Int).map(String.init)
            guard let id, !id.isEmpty, let title = row["title"] as? String, !title.isEmpty else { return nil }
            let artist = (row["artist"] as? String)
                ?? ((row["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", "))
                ?? "Unknown Artist"
            let duration = row["duration"] as? Int
            if let duration { durations[id] = duration }
            let artwork = (row["artwork"] as? String) ?? (row["cover"] as? String)
            let explicit = (row["explicit"] as? Bool) ?? false
            return Track(id: id, title: title, artist: artist, artworkURL: artwork, durationSeconds: duration, isExplicit: explicit)
        }
    }

    private func parseTotalBytes(from http: HTTPURLResponse) -> Int64? {
        if let range = http.value(forHTTPHeaderField: "Content-Range"),
           let slash = range.lastIndex(of: "/"),
           let total = Int64(range[range.index(after: slash)...]) {
            return total
        }
        if let len = http.value(forHTTPHeaderField: "Content-Length"), let val = Int64(len) {
            return val
        }
        return nil
    }

    private func recordFailure() {
        failures += 1
        if failures >= 3 {
            quietUntil = Date().addingTimeInterval(120)
        }
    }
}
