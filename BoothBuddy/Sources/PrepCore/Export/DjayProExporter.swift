import Foundation

public enum DjayProExporter {
    public struct Report: Sendable {
        public let matchedCount: Int
        public let missingCount: Int
        public let files: [URL]
    }

    /// Recheck the exact files chosen in Prep. Never substitute an unreviewed edit at export.
    public static func export(_ plan: ExportPlan, masterMusic: URL, to folder: URL,
                              overwrite: Bool = false) throws -> Report {
        let root = masterMusic.resolvingSymlinksInPath().standardizedFileURL
        let manager = FileManager.default
        var verified = plan
        var byPath = [String: LibraryTrack]()
        verified.all = plan.all.compactMap { track in
            guard !track.isMissing, track.path.hasPrefix("/"),
                  track.path.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return nil }
            let url = URL(fileURLWithPath: track.path, isDirectory: false).resolvingSymlinksInPath().standardizedFileURL
            guard url.pathComponents.starts(with: root.pathComponents),
                  url.path.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  manager.isReadableFile(atPath: url.path) else { return nil }
            var local = track
            local.path = url.path
            byPath[track.path] = local
            return local
        }
        verified.groups = plan.groups.compactMap { group in
            let tracks = group.tracks.compactMap { byPath[$0.path] }
            return tracks.isEmpty ? nil : ExportGroup(name: group.name, tracks: tracks)
        }
        let missing = plan.all.count - verified.all.count
        guard !verified.all.isEmpty else { return Report(matchedCount: 0, missingCount: missing, files: []) }

        let base = folder.appendingPathComponent(ExportPlan.safeName(plan.name), isDirectory: false)
        let files = ["m3u8", "xml"].map { base.appendingPathExtension($0) }
        if !overwrite, let existing = files.first(where: { manager.fileExists(atPath: $0.path) }) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: existing.path])
        }
        let contents = [M3UWriter.render(verified.all), RekordboxXMLWriter.render(verified)]
        for (url, text) in zip(files, contents) {
            try Data(text.utf8).write(to: url, options: overwrite ? .atomic : .withoutOverwriting)
        }
        return Report(matchedCount: verified.all.count, missingCount: missing, files: files)
    }
}
