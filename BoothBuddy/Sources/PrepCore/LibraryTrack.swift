import Foundation

/// One audio file the DJ owns, from Serato, rekordbox, djay Pro, a Music app export or a folder scan.
public struct LibraryTrack: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Source: String, Codable, Sendable { case serato, rekordbox, djayPro, folder, appleMusic }

    public var id: String { path }
    /// Absolute POSIX path on this Mac, e.g. `/Volumes/Gigs/Pop/Song.mp3`.
    public var path: String
    public var title: String
    public var artist: String
    public var album: String?
    public var genre: String?
    public var bpm: Double?
    public var key: String?
    public var durationSeconds: Double?
    public var comment: String?
    public var source: Source
    /// The DJ software reports the file is missing.
    public var isMissing: Bool

    public init(path: String, title: String, artist: String, album: String? = nil, genre: String? = nil,
                bpm: Double? = nil, key: String? = nil, durationSeconds: Double? = nil, comment: String? = nil,
                source: Source, isMissing: Bool = false) {
        self.path = path; self.title = title; self.artist = artist; self.album = album; self.genre = genre
        self.bpm = bpm; self.key = key; self.durationSeconds = durationSeconds; self.comment = comment
        self.source = source; self.isMissing = isMissing
    }

    public var fileName: String { (path as NSString).lastPathComponent }
    public var fileExtension: String { (path as NSString).pathExtension.lowercased() }

    /// Edit tags from the title, the file name and the comment ("clean", "intro", "short edit"...).
    public var versionTags: Set<String> {
        var tags = SongMatcher.versionTags(in: title)
        tags.formUnion(SongMatcher.versionTags(in: (fileName as NSString).deletingPathExtension))
        if let comment {
            let lowered = SongMatcher.fold(comment)
            for word in ["clean", "dirty", "explicit"] where SongMatcher.words(lowered).contains(word) { tags.insert(word) }
        }
        return tags
    }

    public var isClean: Bool { versionTags.contains("clean") }
    public var isExplicit: Bool { versionTags.contains("dirty") || versionTags.contains("explicit") }

    public var displayName: String { artist.isEmpty ? title : "\(artist) - \(title)" }
}

/// Fast lookup of library tracks by normalized title.
public struct LibraryIndex: Sendable {
    public private(set) var tracks: [LibraryTrack]
    private var byTitle: [String: [Int]] = [:]
    private var byWord: [String: Set<Int>] = [:]

    public init(_ tracks: [LibraryTrack]) {
        // Later sources do not duplicate a path already seen.
        var seen = Set<String>()
        self.tracks = tracks.filter { seen.insert($0.path).inserted }
        for (i, track) in self.tracks.enumerated() {
            let key = SongMatcher.titleKey(track.title)
            byTitle[key, default: []].append(i)
            for word in Set(key.split(separator: " ").map(String.init)) where word.count > 2 {
                byWord[word, default: []].insert(i)
            }
        }
    }

    public var count: Int { tracks.count }

    /// Library tracks that are the same song (shared matcher rules).
    public func sameSong(as song: Song) -> [LibraryTrack] {
        let key = SongMatcher.titleKey(song.title)
        return (byTitle[key] ?? []).map { tracks[$0] }.filter {
            SongMatcher.sameSong(title: song.title, artist: song.artist, otherTitle: $0.title, otherArtist: $0.artist)
        }
    }

    /// Close but not certain matches, best first, for the DJ to confirm by hand.
    public func nearMatches(for song: Song, limit: Int = 3) -> [LibraryTrack] {
        let titleWords = Set(SongMatcher.titleKey(song.title).split(separator: " ").map(String.init))
        guard !titleWords.isEmpty else { return [] }
        var candidates = Set<Int>()
        for word in titleWords where word.count > 2 { candidates.formUnion(byWord[word] ?? []) }
        let artistWords = Set(SongMatcher.normalizeArtist(song.artist).split(separator: " ").map(String.init))
        let scored: [(Double, LibraryTrack)] = candidates.compactMap { i in
            let track = tracks[i]
            let trackWords = Set(SongMatcher.titleKey(track.title).split(separator: " ").map(String.init))
            let titleScore = jaccard(titleWords, trackWords)
            let trackArtist = Set(SongMatcher.normalizeArtist(track.artist).split(separator: " ").map(String.init))
            let artistScore = artistWords.isEmpty ? 0.5 : jaccard(artistWords, trackArtist)
            let score = titleScore * 0.7 + artistScore * 0.3
            guard titleScore >= 0.5, score >= 0.55 else { return nil }
            return (score, track)
        }
        return scored.sorted { $0.0 == $1.0 ? $0.1.path < $1.1.path : $0.0 > $1.0 }
            .filter { !SongMatcher.sameSong(title: song.title, artist: song.artist, otherTitle: $0.1.title, otherArtist: $0.1.artist) }
            .prefix(limit).map(\.1)
    }

    private func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 0 : Double(a.intersection(b).count) / Double(union)
    }
}
