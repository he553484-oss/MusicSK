import Foundation

/// Pronunciation respelling for DJ TTS (adapted from Auden `DjPronunciation.kt`, GPLv3).
/// Keeps on-screen text untouched while respelling acronyms/ambiguous names for speech synthesis.
enum DjPronunciation {
    private static let builtInSpanish: [String: String] = [
        "nsqk": "nescuic",
        "mgmt": "eme ge eme te",
        "ac/dc": "a ce de ce",
        "acdc": "a ce de ce",
        "r.e.m.": "erre e eme",
        "rem": "erre e eme",
        "bts": "bi ti es",
        "nct": "en ci ti",
        "exo": "exo",
        "mf doom": "eme efe doom",
        "k/da": "kei di ei",
        "xx": "equis equis",
        "the xx": "the equis equis",
        "m83": "eme ochenta y tres",
        "u2": "iu tu",
        "b52s": "be cincuenta y dos",
        "blink-182": "blink ciento ochenta y dos"
    ]

    static func prepare(_ line: String, names: [String] = []) -> String {
        var result = line
        for (raw, spoken) in builtInSpanish {
            result = replaceCaseInsensitiveWord(in: result, target: raw, replacement: spoken)
        }
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let folded = trimmed.lowercased()
            if let mapped = builtInSpanish[folded] {
                result = replaceCaseInsensitiveWord(in: result, target: trimmed, replacement: mapped)
            } else if trimmed.count >= 2 && trimmed.count <= 4 && trimmed.allSatisfy({ $0.isLetter && $0.isUppercase }) {
                let spelled = trimmed.map(String.init).joined(separator: " ")
                result = replaceCaseInsensitiveWord(in: result, target: trimmed, replacement: spelled)
            }
        }
        return result
    }

    private static func replaceCaseInsensitiveWord(in text: String, target: String, replacement: String) -> String {
        guard !target.isEmpty else { return text }
        let escaped = NSRegularExpression.escapedPattern(for: target)
        guard let regex = try? NSRegularExpression(pattern: "\\b\(escaped)\\b", options: [.caseInsensitive]) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
    }
}
