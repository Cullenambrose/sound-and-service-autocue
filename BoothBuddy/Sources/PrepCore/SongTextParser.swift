import Foundation

/// Reads the free text a client typed for a timeline moment, e.g.
/// `Crazy in Love - Beyonce`, `"At Last" by Etta James`, or just `At Last`.
public enum SongTextParser {
    public struct Parsed: Equatable, Sendable {
        public var title: String
        public var artist: String?
    }

    public static func parse(_ text: String) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for separator in [" - ", " \u{2013} ", " \u{2014} ", " -- "] {
            if let range = trimmed.range(of: separator) {
                let left = unquote(String(trimmed[..<range.lowerBound]))
                let right = unquote(String(trimmed[range.upperBound...]))
                guard !left.isEmpty else { break }
                return Parsed(title: left, artist: right.isEmpty ? nil : right)
            }
        }
        // Only a lowercase " by " separates; "Stand By Me" is a title.
        if let range = trimmed.range(of: " by ", options: [.backwards]) {
            let left = unquote(String(trimmed[..<range.lowerBound]))
            let right = unquote(String(trimmed[range.upperBound...]))
            if !left.isEmpty, !right.isEmpty { return Parsed(title: left, artist: right) }
        }
        return Parsed(title: unquote(trimmed), artist: nil)
    }

    static func unquote(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'\u{201C}\u{201D}\u{2018}\u{2019}")))
    }
}
