import Foundation
import PrepCore

/// Reads artist/title tags from an audio file. The Mac app supplies one built on AVFoundation;
/// without it, names come from the file name.
public protocol TrackTagReader: Sendable {
    func tags(forFileAt path: String) async -> (title: String?, artist: String?, album: String?, genre: String?, durationSeconds: Double?)
}

/// Finds audio files under a folder the DJ picked (read only).
public struct FolderScanner: Sendable {
    public static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "mp4", "wav", "aif", "aiff", "flac", "alac", "ogg"]
    public var tagReader: TrackTagReader?
    public var maxFiles: Int

    public init(tagReader: TrackTagReader? = nil, maxFiles: Int = 200_000) {
        self.tagReader = tagReader; self.maxFiles = maxFiles
    }

    public func audioFiles(under root: String, fileManager: FileManager = .default) -> [String] {
        guard let enumerator = fileManager.enumerator(atPath: root) else { return [] }
        var files: [String] = []
        while let relative = enumerator.nextObject() as? String {
            let name = (relative as NSString).lastPathComponent
            if name.hasPrefix(".") || name == "_Serato_" || name == "PIONEER" {
                enumerator.skipDescendants()
                continue
            }
            guard Self.audioExtensions.contains((name as NSString).pathExtension.lowercased()),
                  enumerator.fileAttributes?[.type] as? FileAttributeType == .typeRegular else { continue }
            let path = (root as NSString).appendingPathComponent(relative)
            guard fileManager.isReadableFile(atPath: path) else { continue }
            files.append(path)
            if files.count >= maxFiles { break }
        }
        return files.sorted()
    }

    public func scan(_ root: String) async -> [LibraryTrack] {
        var tracks: [LibraryTrack] = []
        for path in audioFiles(under: root) {
            let parsed = FilenameTrackParser.parse(fileName: (path as NSString).lastPathComponent)
            var title = parsed.title, artist = parsed.artist ?? ""
            var album: String?, genre: String?, duration: Double?
            if let reader = tagReader {
                let tags = await reader.tags(forFileAt: path)
                if let t = tags.title, !t.isEmpty { title = t }
                if let a = tags.artist, !a.isEmpty { artist = a }
                album = tags.album; genre = tags.genre; duration = tags.durationSeconds
            }
            tracks.append(LibraryTrack(path: path, title: title, artist: artist, album: album, genre: genre,
                                       durationSeconds: duration, source: .folder))
        }
        return tracks
    }
}
