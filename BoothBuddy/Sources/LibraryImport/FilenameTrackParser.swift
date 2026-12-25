import Foundation

/// Guesses artist and title from a file name when there are no tags:
/// `01 - Usher - Yeah! (Clean).mp3`, `Usher - Yeah! (Clean).mp3`, `Yeah!.mp3`.
public enum FilenameTrackParser {
    public struct Parsed: Equatable, Sendable {
        public var title: String
        public var artist: String?
    }

    public static func parse(fileName: String) -> Parsed {
        var base = (fileName as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        base = base.trimmingCharacters(in: .whitespaces)
        var parts = base.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // Drop a leading track number: "01", "01.", "A1".
        if parts.count > 2, isTrackNumber(parts[0]) { parts.removeFirst() }
        if parts.count >= 2 {
            return Parsed(title: parts.dropFirst().joined(separator: " - "), artist: parts[0])
        }
        var title = parts.first ?? base
        if let space = title.firstIndex(of: " "), isTrackNumber(String(title[..<space])) {
            title = String(title[title.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        }
        return Parsed(title: title, artist: nil)
    }

    static func isTrackNumber(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        guard (1...3).contains(t.count) else { return false }
        return t.allSatisfy(\.isNumber) || (t.count == 2 && t.first!.isLetter && t.last!.isNumber)
    }
}
