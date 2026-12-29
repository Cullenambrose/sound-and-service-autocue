import Foundation

/// The prep list for one booking: every client pick, what Booth Buddy found for it,
/// and what the DJ still has to do.
public struct PrepSheet: Equatable, Sendable {
    public enum Section: String, Codable, CaseIterable, Sendable {
        case moments, mustPlay = "must_play", playIfPossible = "play_if_possible", doNotPlay = "do_not_play"

        public var title: String {
            switch self {
            case .moments: return "Moments"
            case .mustPlay: return "Must play"
            case .playIfPossible: return "Play if possible"
            case .doNotPlay: return "Do not play"
            }
        }
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: String
        public var section: Section
        /// The moment this entry belongs to (moments section only).
        public var moment: Moment?
        /// The requested song; nil for a moment the client has not picked a song for yet.
        public var song: Song?
        public var outcome: MatchOutcome
        /// A must-play or moment song that is also on the do-not-play list.
        public var conflictsWithDoNotPlay: Bool

        /// The file that goes into exports (after any choice the DJ made).
        public var chosenTrack: LibraryTrack? { outcome.choice }
    }

    public var event: BookingEvent
    public var entries: [Entry]
    /// Library files matching a do-not-play song: keep them out of the set.
    public var doNotPlayHits: [(song: Song, tracks: [LibraryTrack])] {
        entries.filter { $0.section == .doNotPlay }.compactMap { entry in
            guard let song = entry.song, case let .found(choice, alts, _) = entry.outcome else { return nil }
            return (song, [choice] + alts)
        }
    }

    public static func == (l: PrepSheet, r: PrepSheet) -> Bool {
        l.event == r.event && l.entries == r.entries
    }

    public func entries(in section: Section) -> [Entry] { entries.filter { $0.section == section } }

    /// Songs the DJ needs to get before the gig (must-plays and moments first).
    public var missing: [Entry] {
        entries.filter { $0.section != .doNotPlay && $0.song != nil && !$0.outcome.isFound }
    }

    /// Moments with no song picked yet.
    public var momentsWithoutSong: [Entry] { entries.filter { $0.section == .moments && $0.song == nil } }

    /// Requested songs found, out of requested songs (do-not-play excluded).
    public var readiness: (found: Int, total: Int) {
        let wanted = entries.filter { $0.section != .doNotPlay && $0.song != nil }
        return (wanted.filter { $0.outcome.isFound }.count, wanted.count)
    }

    /// True when every moment and must-play song has a file.
    public var isReady: Bool {
        !entries.contains { ($0.section == .moments || $0.section == .mustPlay) && $0.song != nil && !$0.outcome.isFound }
    }

    /// Tracks in set order: moments, then must-plays, then play-if-possible. No duplicates,
    /// nothing on the do-not-play list.
    public var exportOrder: [(entry: Entry, track: LibraryTrack)] {
        var seen = Set<String>()
        var result: [(Entry, LibraryTrack)] = []
        for section in [Section.moments, .mustPlay, .playIfPossible] {
            for entry in entries(in: section) where !entry.conflictsWithDoNotPlay {
                guard let track = entry.chosenTrack, seen.insert(track.path).inserted else { continue }
                result.append((entry, track))
            }
        }
        return result
    }

    /// Replaces the chosen file for an entry with another file of the same song
    /// (or confirms a "maybe" match by hand).
    public mutating func choose(_ track: LibraryTrack, for entryID: String) {
        guard let i = entries.firstIndex(where: { $0.id == entryID }) else { return }
        switch entries[i].outcome {
        case let .found(choice, alternatives, warnings):
            var all = [choice] + alternatives
            all.removeAll { $0.path == track.path }
            let kept = warnings.filter { $0 != .fileMissing }
            entries[i].outcome = .found(choice: track, alternatives: all, warnings: track.isMissing ? kept + [.fileMissing] : kept)
        case .maybe, .missing:
            entries[i].outcome = .found(choice: track, alternatives: [], warnings: [])
        }
    }
}

/// Builds the prep list from a booking's music plan and the DJ's library.
public enum PrepBuilder {
    public static func build(_ event: BookingEvent, library: LibraryIndex) -> PrepSheet {
        let resolver = TrackResolver(cleanEditsOnly: event.preferences?.cleanEditsOnly ?? false)
        let doNotPlay = event.music.doNotPlay
        func conflicts(_ song: Song?) -> Bool {
            guard let song else { return false }
            return doNotPlay.contains { SongMatcher.sameSong(song, $0) }
        }
        var entries: [PrepSheet.Entry] = []

        let moments = event.music.moments.sorted { $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order }
        for moment in moments {
            // Try each reading of the client's text; keep the first that finds a file.
            let candidates = moment.requestedSongCandidates
            var song = candidates.first
            var outcome: MatchOutcome = song.map { resolver.resolve($0, in: library) } ?? .missing
            for candidate in candidates.dropFirst() where !outcome.isFound {
                let other = resolver.resolve(candidate, in: library)
                if other.isFound { song = candidate; outcome = other }
            }
            entries.append(.init(id: "moment:\(moment.id)", section: .moments, moment: moment, song: song,
                                 outcome: outcome, conflictsWithDoNotPlay: conflicts(song)))
        }
        for (section, songs) in [(PrepSheet.Section.mustPlay, event.music.mustPlay),
                                 (.playIfPossible, event.music.playIfPossible)] {
            for (i, song) in songs.enumerated() {
                entries.append(.init(id: "\(section.rawValue):\(song.id):\(i)", section: section, moment: nil, song: song,
                                     outcome: resolver.resolve(song, in: library), conflictsWithDoNotPlay: conflicts(song)))
            }
        }
        for (i, song) in doNotPlay.enumerated() {
            // For do-not-play, every file of the song is a hit; there is no "best" pick.
            let same = library.sameSong(as: song).sorted { $0.path < $1.path }
            let outcome: MatchOutcome = same.isEmpty ? .missing
                : .found(choice: same[0], alternatives: Array(same.dropFirst()), warnings: [])
            entries.append(.init(id: "do_not_play:\(song.id):\(i)", section: .doNotPlay, moment: nil, song: song,
                                 outcome: outcome, conflictsWithDoNotPlay: false))
        }
        return PrepSheet(event: event, entries: entries)
    }
}
