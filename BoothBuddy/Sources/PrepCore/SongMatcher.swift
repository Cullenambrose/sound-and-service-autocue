import Foundation

/// Same-song rules shared with the booking platform (`contracts/fixtures/matcher-cases.json`).
///
/// Two songs are the same when their normalized title and normalized primary artist
/// are equal. Normalizing:
/// 1. lowercase, strip accents (Beyoncé = Beyonce);
/// 2. artists: keep the primary artist (cut at `feat.`, `ft.`, `featuring`, `with`; `&` is kept);
/// 3. titles: drop bracketed featuring credits `(feat. X)` / `[with X]` and a trailing ` feat. X`
///    (a bare `with` inside a title is part of the title: "Stay With Me" is not "Stay");
/// 4. titles: drop bracketed or dash-suffixed DJ-pool / edit tags (Clean, Dirty, Intro, Re-Drum,
///    Short Edit, Chorus Intro, Radio Edit, Extended, Remastered...). Other brackets stay, so
///    "Love Story (Taylor's Version)" is a different song from "Love Story";
/// 5. drop apostrophes and periods, turn other punctuation into spaces, collapse spaces.
public enum SongMatcher {
    /// Words that, alone or combined, describe an edit of the same recording.
    static let versionWords: Set<String> = [
        "clean", "dirty", "explicit", "intro", "outro", "redrum", "re-drum", "short", "edit",
        "chorus", "radio", "extended", "mix", "original", "quick", "hit", "acapella", "instrumental",
        "remaster", "remastered", "version", "single", "album", "dj", "hype", "transition",
        "verse", "clap", "in", "out", "snippet", "slam", "remix"
    ]
    /// A bracket is an edit tag only when it contains one of these anchor words.
    static let versionAnchors: Set<String> = [
        "clean", "dirty", "explicit", "intro", "outro", "redrum", "re-drum", "short", "edit",
        "radio", "extended", "remaster", "remastered", "quick", "acapella", "instrumental",
        "hype", "transition", "snippet", "slam"
    ]
    /// `remix` names a different recording, so a bracket containing it is never stripped.
    static let identityWords: Set<String> = ["remix", "rmx", "live", "acoustic", "cover", "taylor's", "taylors", "unplugged", "bootleg", "flip", "mashup", "vip"]

    static let featuringMarkers = ["featuring", "feat.", "feat", "ft.", "ft"]

    public static func sameSong(_ a: Song, _ b: Song) -> Bool {
        sameSong(title: a.title, artist: a.artist, otherTitle: b.title, otherArtist: b.artist)
    }

    public static func sameSong(title: String, artist: String, otherTitle: String, otherArtist: String) -> Bool {
        let ta = normalizeTitle(title), tb = normalizeTitle(otherTitle)
        guard !ta.isEmpty, ta == tb else { return false }
        let aa = normalizeArtist(artist), ab = normalizeArtist(otherArtist)
        // A request with no artist matches any artist with the same title.
        if aa.isEmpty || ab.isEmpty { return true }
        return aa == ab
    }

    /// Key used to index a library by title.
    public static func titleKey(_ title: String) -> String { normalizeTitle(title) }

    public static func normalizeTitle(_ raw: String) -> String {
        var s = fold(raw)
        s = stripBrackets(s, removeWhen: { inner in isFeaturing(inner) || isVersionTag(inner) })
        s = stripDashSuffix(s)
        s = cutAtFeaturing(s, includeWith: false)
        return clean(s)
    }

    public static func normalizeArtist(_ raw: String) -> String {
        var s = fold(raw)
        s = stripBrackets(s, removeWhen: { isFeaturing($0) })
        s = cutAtFeaturing(s, includeWith: true)
        return clean(s)
    }

    /// Edit tags found in a title or file name, lowercased, e.g. ["clean", "intro"].
    public static func versionTags(in raw: String) -> Set<String> {
        let s = fold(raw)
        var tags = Set<String>()
        let candidates = bracketContents(s) + (dashSuffix(s).map { [$0] } ?? [])
        for inner in candidates where isVersionTag(inner) {
            let words = words(inner)
            for w in words where versionAnchors.contains(w) || w == "dirty" || w == "clean" || w == "explicit" {
                tags.insert(w == "re-drum" ? "redrum" : w)
            }
            let joined = words.joined(separator: " ")
            for phrase in ["short edit", "radio edit", "chorus intro", "quick hit", "extended mix", "clap in"] where joined.contains(phrase) {
                tags.insert(phrase)
            }
        }
        return tags
    }

    /// Normalized form of a requested version such as "Short Edit" -> "short edit".
    public static func normalizeVersion(_ raw: String) -> String {
        clean(fold(raw)).replacingOccurrences(of: "re drum", with: "redrum")
    }

    // MARK: - Helpers

    static func fold(_ raw: String) -> String {
        var out = ""
        for scalar in raw.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            if scalar.properties.generalCategory == .nonspacingMark { continue }
            switch scalar {
            case "ø": out += "o"
            case "æ": out += "ae"
            case "œ": out += "oe"
            case "ß": out += "ss"
            case "ł": out += "l"
            case "đ": out += "d"
            case "\u{2019}", "\u{2018}", "`", "\u{00B4}": out += "'"
            case "\u{2013}", "\u{2014}": out += "-"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { $0.isWhitespace || $0 == "/" || $0 == "," })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "().[]{}")) }
            .filter { !$0.isEmpty }
    }

    static func isFeaturing(_ inner: String) -> Bool {
        guard let first = words(inner).first else { return false }
        return featuringMarkers.contains(first) || first == "with"
    }

    static func isVersionTag(_ inner: String) -> Bool {
        let ws = words(inner).map { $0.replacingOccurrences(of: "-", with: "") == "redrum" ? "redrum" : $0 }
        guard !ws.isEmpty else { return false }
        if ws.contains(where: { identityWords.contains($0) }) { return false }
        guard ws.contains(where: { versionAnchors.contains($0) }) else { return false }
        // Allow years and bpm numbers, e.g. "Remastered 2011", "Intro 128".
        return ws.allSatisfy { versionWords.contains($0) || $0.allSatisfy(\.isNumber) }
    }

    static func bracketContents(_ s: String) -> [String] {
        var results: [String] = []
        var depth = 0, current = ""
        for ch in s {
            if ch == "(" || ch == "[" { if depth > 0 { current.append(ch) }; depth += 1; continue }
            if ch == ")" || ch == "]" {
                if depth > 0 { depth -= 1; if depth == 0 { results.append(current); current = "" } else { current.append(ch) } }
                continue
            }
            if depth > 0 { current.append(ch) }
        }
        return results
    }

    static func stripBrackets(_ s: String, removeWhen: (String) -> Bool) -> String {
        var out = "", depth = 0, current = ""
        for ch in s {
            if ch == "(" || ch == "[" {
                if depth > 0 { current.append(ch) }
                depth += 1
                continue
            }
            if ch == ")" || ch == "]" {
                guard depth > 0 else { out.append(" "); continue }
                depth -= 1
                if depth == 0 {
                    if !removeWhen(current) { out += " (" + current + ") " }
                    current = ""
                } else { current.append(ch) }
                continue
            }
            if depth > 0 { current.append(ch) } else { out.append(ch) }
        }
        if depth > 0 { out += " " + current }
        return out
    }

    /// "Hey Ya! - Radio Edit" -> suffix "radio edit".
    static func dashSuffix(_ s: String) -> String? {
        guard let range = s.range(of: " - ", options: .backwards) else { return nil }
        return String(s[range.upperBound...])
    }

    static func stripDashSuffix(_ s: String) -> String {
        guard let range = s.range(of: " - ", options: .backwards) else { return s }
        let suffix = String(s[range.upperBound...])
        return isVersionTag(suffix) ? String(s[..<range.lowerBound]) : s
    }

    static func cutAtFeaturing(_ s: String, includeWith: Bool) -> String {
        let tokens = s.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var kept: [String] = []
        for (index, token) in tokens.enumerated() {
            let t = token.trimmingCharacters(in: CharacterSet(charactersIn: "(),[]"))
            let isMarker = featuringMarkers.contains(t) || (includeWith && t == "with")
            if isMarker && index > 0 && !kept.allSatisfy(\.isEmpty) { break }
            kept.append(token)
        }
        return kept.joined(separator: " ")
    }

    static func clean(_ s: String) -> String {
        var out = ""
        for ch in s {
            if ch == "'" || ch == "." { continue }
            if ch.isLetter || ch.isNumber { out.append(ch) } else { out.append(" ") }
        }
        return out.split(separator: " ").joined(separator: " ")
    }
}
