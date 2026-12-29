import Foundation

/// Writes Booth Buddy's crates into Serato's `_Serato_/Subcrates` folders.
///
/// Safety rules:
/// - Only files named `Booth Buddy%%...crate` are ever created, replaced or removed.
/// - `database V2` and every other Serato file are never touched.
/// - Crates are written only when the client's plan is confirmed or locked.
/// - Files are written atomically (temporary file, then rename).
public enum SeratoCrateWriter {
    public static let versionString = "1.0/Serato ScratchLive Crate"
    public static let separator = "%%"

    public struct CrateFile: Equatable, Sendable {
        /// e.g. `/Volumes/Gigs/_Serato_/Subcrates/Booth Buddy%%2027-03-14 Sarah wedding%%Must play.crate`
        public var path: String
        public var bytes: [UInt8]
        public var trackCount: Int
    }

    public enum WriteError: Error, Equatable, CustomStringConvertible {
        case planNotConfirmed
        case nothingToWrite
        case refusedName(String)
        case missingSeratoFolder(String)

        public var description: String {
            switch self {
            case .planNotConfirmed:
                return "The client hasn't confirmed this music plan yet. Booth Buddy writes Serato crates once the plan is confirmed or locked. You can still save a playlist file to any folder."
            case .nothingToWrite:
                return "None of the client's songs are in your library yet, so there is no crate to write."
            case .refusedName(let name):
                return "Booth Buddy only writes its own crates and left \(name) alone."
            case .missingSeratoFolder(let path):
                return "Serato's folder was not found at \(path). Open Serato once on this drive, then try again."
            }
        }
    }

    /// Splits an absolute path into the Serato library it belongs to and the path Serato stores.
    /// `/Volumes/Gigs/Pop/a.mp3` -> (`/Volumes/Gigs/_Serato_`, `Pop/a.mp3`);
    /// `/Users/me/Music/a.mp3` -> (`<home Music>/_Serato_`, `Users/me/Music/a.mp3`).
    public static func location(of path: String, homeSeratoFolder: String) -> (seratoFolder: String, storedPath: String) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if parts.count > 2, parts[0] == "Volumes" {
            let volume = "/Volumes/" + parts[1]
            return (volume + "/_Serato_", parts.dropFirst(2).joined(separator: "/"))
        }
        return (homeSeratoFolder, parts.joined(separator: "/"))
    }

    /// The bytes of one crate file listing `storedPaths` in order.
    public static func crateBytes(storedPaths: [String]) -> [UInt8] {
        var bytes = SeratoTLV.encode("vrsn", SeratoTLV.text(versionString))
        bytes += SeratoTLV.encode("osrt", SeratoTLV.encode("tvcn", SeratoTLV.text("#")) + SeratoTLV.encode("brev", [0]))
        for column in ["song", "artist", "bpm", "key", "length"] {
            bytes += SeratoTLV.encode("ovct", SeratoTLV.encode("tvcn", SeratoTLV.text(column)) + SeratoTLV.encode("tvcw", SeratoTLV.text("0")))
        }
        for path in storedPaths {
            bytes += SeratoTLV.encode("otrk", SeratoTLV.encode("ptrk", SeratoTLV.text(path)))
        }
        return bytes
    }

    /// Reads the track paths stored in a crate (nested or legacy flat `ptrk`).
    public static func storedPaths(inCrate bytes: [UInt8]) throws -> [String] {
        var paths: [String] = []
        for record in try SeratoTLV.parse(bytes) {
            if record.tag == "otrk" {
                for child in try SeratoTLV.parse(record.payload) where child.tag == "ptrk" {
                    paths.append(SeratoTLV.decodeText(child.payload))
                }
            } else if record.tag == "ptrk" {
                paths.append(SeratoTLV.decodeText(record.payload))
            }
        }
        return paths
    }

    /// Crate file name for a nested crate: `Booth Buddy%%<booking>%%<group>.crate`.
    public static func fileName(_ components: [String]) -> String {
        ([ExportPlan.rootName] + components.map(ExportPlan.safeName)).joined(separator: separator) + ".crate"
    }

    /// Plans the crate files for a booking, one set per drive that holds its tracks.
    public static func files(for plan: ExportPlan, homeSeratoFolder: String) -> [CrateFile] {
        var byFolder: [String: [(group: String?, stored: String)]] = [:]
        func add(_ tracks: [LibraryTrack], group: String?) {
            for track in tracks {
                let loc = location(of: track.path, homeSeratoFolder: homeSeratoFolder)
                byFolder[loc.seratoFolder, default: []].append((group, loc.storedPath))
            }
        }
        add(plan.all, group: nil)
        for group in plan.groups { add(group.tracks, group: group.name) }

        var files: [CrateFile] = []
        for folder in byFolder.keys.sorted() {
            let entries = byFolder[folder]!
            let subcrates = folder + "/Subcrates/"
            let whole = entries.filter { $0.group == nil }.map(\.stored)
            files.append(CrateFile(path: subcrates + fileName([plan.name]), bytes: crateBytes(storedPaths: whole), trackCount: whole.count))
            for group in plan.groups {
                let paths = entries.filter { $0.group == group.name }.map(\.stored)
                guard !paths.isEmpty else { continue }
                files.append(CrateFile(path: subcrates + fileName([plan.name, group.name]), bytes: crateBytes(storedPaths: paths), trackCount: paths.count))
            }
        }
        return files
    }

    /// Writes the crates. Removes this booking's older Booth Buddy crates that are no longer
    /// part of the plan (for example a moment the client removed). Returns written paths.
    @discardableResult
    public static func write(_ plan: ExportPlan, event: BookingEvent, homeSeratoFolder: String,
                             fileManager: FileManager = .default) throws -> [String] {
        guard event.canWriteCrates else { throw WriteError.planNotConfirmed }
        guard !plan.all.isEmpty else { throw WriteError.nothingToWrite }
        let files = files(for: plan, homeSeratoFolder: homeSeratoFolder)
        let ownPrefix = ExportPlan.rootName + separator
        let bookingPrefix = fileName([plan.name]).replacingOccurrences(of: ".crate", with: "")

        for folder in Set(files.map { ($0.path as NSString).deletingLastPathComponent }) {
            let seratoFolder = (folder as NSString).deletingLastPathComponent
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: seratoFolder, isDirectory: &isDir), isDir.boolValue else {
                throw WriteError.missingSeratoFolder(seratoFolder)
            }
            try fileManager.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        var written: [String] = []
        for file in files {
            let name = (file.path as NSString).lastPathComponent
            guard name.hasPrefix(ownPrefix), name.hasSuffix(".crate") else { throw WriteError.refusedName(name) }
            let temp = (file.path as NSString).deletingLastPathComponent + "/.boothbuddy-\(UUID().uuidString).tmp"
            guard fileManager.createFile(atPath: temp, contents: Data(file.bytes)) else {
                throw CocoaError(.fileWriteUnknown)
            }
            if fileManager.fileExists(atPath: file.path) {
                #if os(macOS)
                _ = try fileManager.replaceItemAt(URL(fileURLWithPath: file.path), withItemAt: URL(fileURLWithPath: temp))
                #else
                try fileManager.removeItem(atPath: file.path)
                try fileManager.moveItem(atPath: temp, toPath: file.path)
                #endif
            } else {
                try fileManager.moveItem(atPath: temp, toPath: file.path)
            }
            written.append(file.path)
        }
        // Clean up stale subcrates of this booking only.
        let keep = Set(written)
        for folder in Set(files.map { ($0.path as NSString).deletingLastPathComponent }) {
            for name in (try? fileManager.contentsOfDirectory(atPath: folder)) ?? [] {
                let full = folder + "/" + name
                guard name.hasPrefix(bookingPrefix + separator), name.hasSuffix(".crate"), !keep.contains(full) else { continue }
                try? fileManager.removeItem(atPath: full)
            }
        }
        return written
    }
}
