import Foundation

/// What Booth Buddy found in the library for one requested song.
public enum MatchOutcome: Equatable, Sendable {
    /// The same song is in the library. `choice` is the file Booth Buddy picked;
    /// `alternatives` are other files of the same song (other edits or duplicates).
    case found(choice: LibraryTrack, alternatives: [LibraryTrack], warnings: [MatchWarning])
    /// Nothing certain, but these look close. The DJ confirms by hand.
    case maybe([LibraryTrack])
    /// Not in the library.
    case missing

    public var choice: LibraryTrack? {
        if case let .found(choice, _, _) = self { return choice }
        return nil
    }

    public var isFound: Bool { choice != nil }
}

public enum MatchWarning: String, Codable, Equatable, Sendable {
    /// The client asked for clean edits and only an explicit or unmarked file was found.
    case noCleanEdit
    /// The client asked for a specific edit (e.g. Short Edit) that is not in the library.
    case requestedVersionMissing
    /// The DJ software marks the chosen file as missing on disk.
    case fileMissing

    public var message: String {
        switch self {
        case .noCleanEdit: return "No clean edit found. Check the lyrics before playing."
        case .requestedVersionMissing: return "The edit the client asked for is not in your library."
        case .fileMissing: return "Your DJ software says this file is missing."
        }
    }
}

/// Picks the best library file for a requested song.
public struct TrackResolver: Sendable {
    public var cleanEditsOnly: Bool

    public init(cleanEditsOnly: Bool = false) { self.cleanEditsOnly = cleanEditsOnly }

    public func resolve(_ song: Song, in index: LibraryIndex) -> MatchOutcome {
        let same = index.sameSong(as: song)
        guard !same.isEmpty else {
            let near = index.nearMatches(for: song)
            return near.isEmpty ? .missing : .maybe(near)
        }
        let requested = song.version.map(SongMatcher.normalizeVersion).flatMap { $0.isEmpty ? nil : $0 }
        let ranked = same.sorted { a, b in
            let sa = score(a, requested: requested), sb = score(b, requested: requested)
            return sa == sb ? a.path < b.path : sa > sb
        }
        let choice = ranked[0]
        var warnings: [MatchWarning] = []
        if let requested, !matchesVersion(choice, requested) { warnings.append(.requestedVersionMissing) }
        if cleanEditsOnly && !choice.isClean { warnings.append(.noCleanEdit) }
        if choice.isMissing { warnings.append(.fileMissing) }
        return .found(choice: choice, alternatives: Array(ranked.dropFirst()), warnings: warnings)
    }

    func matchesVersion(_ track: LibraryTrack, _ requested: String) -> Bool {
        let tags = track.versionTags
        if tags.contains(requested) { return true }
        let words = requested.split(separator: " ").map(String.init)
        return !words.isEmpty && words.allSatisfy { tags.contains($0) || ($0 == "edit" && !tags.isEmpty) }
    }

    func score(_ track: LibraryTrack, requested: String?) -> Int {
        var s = 0
        if track.isMissing { s -= 1000 }
        if let requested, matchesVersion(track, requested) { s += 100 }
        if cleanEditsOnly {
            if track.isClean { s += 60 }
            if track.isExplicit { s -= 80 }
        } else if track.isClean && requested == nil {
            // Without a clean-only rule, prefer the regular recording over a clean edit.
            s -= 5
        }
        switch track.fileExtension {
        case "wav", "aif", "aiff", "flac", "alac": s += 4
        case "m4a", "aac", "mp4": s += 3
        case "mp3": s += 2
        default: break
        }
        return s
    }
}
