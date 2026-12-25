import Foundation
import PrepCore

/// Reads Serato's `_Serato_/database V2` (read only). Never writes to it.
public enum SeratoDatabaseReader {
    public enum ReadError: Error, Equatable, CustomStringConvertible {
        case notSeratoDatabase
        case unreadable(String)
        public var description: String {
            switch self {
            case .notSeratoDatabase: return "That file isn't a Serato library database."
            case .unreadable(let why): return "Booth Buddy couldn't read the Serato library (\(why))."
            }
        }
    }

    /// - Parameter volumeRoot: the drive the database belongs to: `/` for the database in
    ///   `~/Music/_Serato_`, or `/Volumes/<Drive>` for one on an external drive.
    public static func read(_ bytes: [UInt8], volumeRoot: String) throws -> [LibraryTrack] {
        let records: [SeratoTLV.Record]
        do { records = try SeratoTLV.parse(bytes) } catch { throw ReadError.unreadable("damaged file") }
        guard let first = records.first, first.tag == "vrsn",
              SeratoTLV.decodeText(first.payload).lowercased().contains("serato") else { throw ReadError.notSeratoDatabase }
        var tracks: [LibraryTrack] = []
        for record in records where record.tag == "otrk" {
            guard let fields = try? SeratoTLV.parse(record.payload) else { continue }
            var text: [String: String] = [:]
            var missing = false
            for field in fields {
                switch field.tag.first {
                case "t", "p": text[field.tag] = SeratoTLV.decodeText(field.payload)
                case "b" where field.tag == "bmis": missing = field.payload.first == 1
                default: break
                }
            }
            guard let stored = text["pfil"], !stored.isEmpty else { continue }
            let path = absolutePath(stored, volumeRoot: volumeRoot)
            let fallback = FilenameTrackParser.parse(fileName: (path as NSString).lastPathComponent)
            let title = nonEmpty(text["tsng"]) ?? fallback.title
            let artist = nonEmpty(text["tart"]) ?? fallback.artist ?? ""
            tracks.append(LibraryTrack(
                path: path, title: title, artist: artist,
                album: nonEmpty(text["talb"]), genre: nonEmpty(text["tgen"]),
                bpm: text["tbpm"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) },
                key: nonEmpty(text["tkey"]), durationSeconds: text["tlen"].flatMap(parseLength),
                comment: nonEmpty(text["tcom"]), source: .serato, isMissing: missing))
        }
        return tracks
    }

    public static func read(fileAt path: String, volumeRoot: String) throws -> [LibraryTrack] {
        guard let data = FileManager.default.contents(atPath: path) else { throw ReadError.unreadable("file not found") }
        return try read([UInt8](data), volumeRoot: volumeRoot)
    }

    static func absolutePath(_ stored: String, volumeRoot: String) -> String {
        if stored.hasPrefix("/") { return stored }
        let root = volumeRoot.hasSuffix("/") ? String(volumeRoot.dropLast()) : volumeRoot
        return root + "/" + stored
    }

    /// Serato stores length as text such as `03:45.12` or `225.1`.
    static func parseLength(_ raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: ":")
        if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { return m * 60 + s }
        if parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) { return h * 3600 + m * 60 + s }
        return Double(raw)
    }

    static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
