import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import PrepCore

/// Only files in the selected audio index can match. Playlist paths never trigger
/// filesystem lookups on old drives or remote hosts.
public struct DjayProLibraryReader: Sendable {
    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Master Music", isDirectory: true)
    }
    public let masterMusic: URL
    private let scanner: FolderScanner

    public init(masterMusic: URL = defaultFolder, tagReader: TrackTagReader? = nil) {
        self.masterMusic = masterMusic.standardizedFileURL
        scanner = FolderScanner(tagReader: tagReader, maxFiles: .max)
    }

    public enum Strategy: String, Sendable { case exactPath, filename, artistTitle }
    public struct Entry: Sendable {
        public let originalPath: String
        public let track: LibraryTrack
        public let strategy: Strategy?
        public let missingReason: String?
        public var resolvedURL: URL? { track.isMissing ? nil : URL(fileURLWithPath: track.path, isDirectory: false) }
    }
    public struct Report: Sendable {
        public let entries: [Entry]
        public var matched: [LibraryTrack] { entries.filter { !$0.track.isMissing }.map(\.track) }
        public var missing: [Entry] { entries.filter { $0.track.isMissing } }
    }

    public func scan() async throws -> [LibraryTrack] {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: masterMusic.path, isDirectory: &directory),
              directory.boolValue, FileManager.default.isReadableFile(atPath: masterMusic.path)
        else { throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: masterMusic.path]) }
        var tracks = await scanner.scan(masterMusic.path)
        for i in tracks.indices { tracks[i].source = .djayPro }
        return tracks
    }

    public func read(_ playlist: URL) async throws -> Report {
        let rows = try Self.parse(playlist)
        let files = try await scan()
        let paths = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        let names = Dictionary(grouping: files) { $0.fileName.lowercased() }
        let songs = Dictionary(grouping: files, by: Self.songKey)
        let entries = rows.map { row -> Entry in
            var track = row
            let path = Self.localPath(row.path)
            let name = (path as NSString).lastPathComponent
            let guess = FilenameTrackParser.parse(fileName: name)
            if track.title.isEmpty { track.title = guess.title }
            if track.artist.isEmpty { track.artist = guess.artist ?? "" }

            func match(_ file: LibraryTrack, _ strategy: Strategy) -> Entry {
                track.path = file.path
                if row.title.isEmpty { track.title = file.title }
                if row.artist.isEmpty { track.artist = file.artist }
                track.durationSeconds = track.durationSeconds ?? file.durationSeconds
                return Entry(originalPath: row.path, track: track, strategy: strategy, missingReason: nil)
            }
            if !path.isEmpty {
                for base in [playlist.deletingLastPathComponent(), masterMusic] {
                    let candidate = URL(fileURLWithPath: path, isDirectory: false, relativeTo: base).standardizedFileURL
                    if let local = paths[candidate.path] { return match(local, .exactPath) }
                }
            }
            let sameName = names[name.lowercased()] ?? []
            if sameName.count == 1 { return match(sameName[0], .filename) }
            let key = Self.songKey(track)
            let sameSong = sameName.isEmpty ? songs[key] ?? [] : sameName.filter { Self.songKey($0) == key }
            if sameSong.count == 1 && !key.hasSuffix("|") { return match(sameSong[0], .artistTitle) }
            track.isMissing = true
            let ambiguous = sameName.count > 1 || sameSong.count > 1
            return Entry(originalPath: row.path, track: track, strategy: nil,
                         missingReason: ambiguous ? "Multiple local matches" : "Not found in Master Music")
        }
        return Report(entries: entries)
    }

    private static func songKey(_ track: LibraryTrack) -> String {
        func normalize(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .filter { $0.isLetter || $0.isNumber }
        }
        return normalize(track.artist) + "|" + normalize(track.title)
    }

    private static func localPath(_ value: String) -> String {
        if value.lowercased().hasPrefix("file:") { return URL(string: value)?.path ?? "" }
        return value.contains("://") ? "" : value.replacingOccurrences(of: "\\", with: "/")
    }

    private static func parse(_ url: URL) throws -> [LibraryTrack] {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        switch url.pathExtension.lowercased() {
        case "xml": return try xml(Data(contentsOf: url))
        case "csv": return try csv(String(contentsOf: url, encoding: .utf8))
        case "m3u", "m3u8":
            var pending: LibraryTrack?
            var tracks = [LibraryTrack]()
            for raw in try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{feff}")))
                if line.uppercased().hasPrefix("#EXTINF:") {
                    let parts = line.dropFirst(8).split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                    let label = parts.count == 2 ? String(parts[1]) : ""
                    let parsed = FilenameTrackParser.parse(fileName: label + ".mp3")
                    pending = LibraryTrack(path: "", title: parsed.title, artist: parsed.artist ?? "",
                                           durationSeconds: duration(String(parts[0])), source: .djayPro)
                } else if !line.isEmpty && !line.hasPrefix("#") {
                    var track = pending ?? LibraryTrack(path: "", title: "", artist: "", source: .djayPro)
                    track.path = line
                    tracks.append(track)
                    pending = nil
                }
            }
            return tracks
        default: throw CocoaError(.fileReadUnknown)
        }
    }

    private static func duration(_ text: String) -> Double? {
        var seconds = 0.0
        for part in text.split(separator: ":", omittingEmptySubsequences: false) {
            guard let n = Double(part), n >= 0 else { return nil }
            seconds = seconds * 60 + n
        }
        return seconds < Double(Int.max) ? seconds : nil
    }

    private static func csv(_ text: String) throws -> [LibraryTrack] {
        let header = text.prefix { !$0.isNewline }
        let separator: Character = header.contains("\t") ? "\t" : header.contains(";") ? ";" : ","
        var rows = [[String]](), row = [String](), field = ""
        var quoted = false
        var chars = text.drop(while: { $0 == "\u{feff}" })[...]
        while let c = chars.popFirst() {
            if c == "\"" {
                if quoted && chars.first == "\"" { field.append(c); chars.removeFirst() }
                else { quoted.toggle() }
            } else if !quoted && (c == separator || c.isNewline) {
                row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
                field = ""
                if c.isNewline { rows.append(row); row = [] }
            } else { field.append(c) }
        }
        guard !quoted, let first = rows.first else { throw CocoaError(.fileReadCorruptFile) }
        rows.append(row + [field.trimmingCharacters(in: .whitespacesAndNewlines)])
        let headers = first.map { $0.lowercased().filter(\.isLetter) }
        let titles = ["title", "name", "tracktitle", "trackname"]
        let paths = ["location", "file", "filepath", "path", "filename", "filelocation", "url"]
        guard headers.contains(where: (titles + paths).contains) else { throw CocoaError(.fileReadCorruptFile) }
        return rows.dropFirst().compactMap { values in
            func value(_ keys: [String]) -> String? {
                for key in keys {
                    if let i = headers.firstIndex(of: key), i < values.count, !values[i].isEmpty { return values[i] }
                }
                return nil
            }
            let path = value(paths), title = value(titles)
            guard path != nil || title != nil else { return nil }
            return LibraryTrack(path: path ?? "", title: title ?? "", artist: value(["artist", "artists"]) ?? "",
                                bpm: value(["bpm", "tempo"]).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil },
                                key: value(["key", "musicalkey"]), durationSeconds: value(["duration", "time", "length"]).flatMap(duration),
                                source: .djayPro)
        }
    }

    private static func xml(_ data: Data) throws -> [LibraryTrack] {
        let doc = try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        guard let root = doc.rootElement(), root.name == "DJ_PLAYLISTS" else { throw CocoaError(.fileReadCorruptFile) }
        var collection = [LibraryTrack](), byID = [String: LibraryTrack]()
        for case let node as XMLElement in try root.nodes(forXPath: "COLLECTION/TRACK") {
            func attr(_ key: String) -> String? { node.attribute(forName: key)?.stringValue }
            let track = LibraryTrack(path: attr("Location") ?? "", title: attr("Name") ?? "", artist: attr("Artist") ?? "",
                                     album: attr("Album"), genre: attr("Genre"),
                                     bpm: attr("AverageBpm").flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil },
                                     key: attr("Tonality"), durationSeconds: attr("TotalTime").flatMap(duration),
                                     comment: attr("Comments"), source: .djayPro)
            collection.append(track)
            if let id = attr("TrackID") { byID[id] = track }
        }
        // Our group playlists repeat the whole set. Import its ordered membership once.
        let whole = try root.nodes(forXPath: "PLAYLISTS//NODE[@Name='00 Whole set']/TRACK")
        let ownExport = root.elements(forName: "PRODUCT").first?.attribute(forName: "Name")?.stringValue == "Booth Buddy"
        let refs = try ownExport && !whole.isEmpty ? whole : root.nodes(forXPath: "PLAYLISTS//TRACK")
        if refs.isEmpty { return collection }
        return refs.compactMap { node in
            guard let element = node as? XMLElement else { return nil }
            let key = element.attribute(forName: "Key")?.stringValue ?? ""
            return byID[key] ?? LibraryTrack(path: element.attribute(forName: "Location")?.stringValue ?? (key.hasPrefix("file:") ? key : ""),
                                             title: "", artist: "", source: .djayPro)
        }
    }
}
