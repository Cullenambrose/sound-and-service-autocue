import Foundation

/// A printable prep sheet: every client pick, its moment and time, and what was found.
public enum CSVPrepSheetWriter {
    public static func render(_ sheet: PrepSheet) -> String {
        var rows = [["List", "Moment", "Time", "Title", "Artist", "Edit wanted", "Status", "File", "Notes"]]
        for entry in sheet.entries {
            let status: String
            switch entry.outcome {
            case .found(_, _, let warnings):
                if entry.section == .doNotPlay { status = "In library: keep out" }
                else if entry.conflictsWithDoNotPlay { status = "Also on do-not-play: ask client" }
                else { status = warnings.isEmpty ? "Ready" : "Ready, check: " + warnings.map(\.message).joined(separator: " ") }
            case .maybe: status = entry.section == .doNotPlay ? "Not in library" : "Check a close match"
            case .missing:
                if entry.section == .doNotPlay { status = "Not in library" }
                else { status = entry.song == nil ? "No song picked yet" : "Get this song" }
            }
            let notes = [entry.song?.notes, entry.moment?.notes].compactMap { $0 }.joined(separator: " ")
            rows.append([
                entry.section.title,
                entry.moment?.title ?? "",
                entry.moment?.time ?? "",
                entry.song?.title ?? "",
                entry.song?.artist ?? "",
                entry.song?.version ?? entry.moment?.cue?.version ?? "",
                status,
                entry.section == .doNotPlay ? "" : (entry.chosenTrack?.path ?? ""),
                notes,
            ])
        }
        return rows.map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    static func escape(_ field: String) -> String {
        // Neutralize spreadsheet formulas from client-typed text.
        var value = field
        if let first = value.first, "=+-@\t\r".contains(first) { value = "'" + value }
        if value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
