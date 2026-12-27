import Foundation

public enum ExportTarget: String, Codable, CaseIterable, Sendable {
    case serato, rekordbox, djayPro, m3u, csv

    public var label: String {
        switch self {
        case .serato: return "Serato crates"
        case .rekordbox: return "rekordbox playlist"
        case .djayPro: return "Export for djay Pro"
        case .m3u: return "Playlist file (VirtualDJ, Engine DJ)"
        case .csv: return "Prep sheet (CSV)"
        }
    }
}

/// One named group of tracks in set order, e.g. "01 First dance" or "Must play".
public struct ExportGroup: Equatable, Sendable {
    public var name: String
    public var tracks: [LibraryTrack]
}

/// What gets exported for a booking: a parent list with everything plus one group
/// per moment, must-plays and play-if-possible.
public struct ExportPlan: Equatable, Sendable {
    public static let rootName = "Booth Buddy"

    public var name: String
    public var all: [LibraryTrack]
    public var groups: [ExportGroup]

    public init(sheet: PrepSheet) {
        name = ExportPlan.exportName(for: sheet.event)
        let ordered = sheet.exportOrder
        all = ordered.map(\.track)
        var groups: [ExportGroup] = []
        var number = 0
        for (entry, track) in ordered where entry.section == .moments {
            number += 1
            let title = entry.moment?.title.isEmpty == false ? entry.moment!.title : (entry.moment?.kind ?? "Moment")
            groups.append(ExportGroup(name: String(format: "%02d %@", number, ExportPlan.safeName(title)), tracks: [track]))
        }
        let must = ordered.filter { $0.entry.section == .mustPlay }.map(\.track)
        if !must.isEmpty { groups.append(ExportGroup(name: "Must play", tracks: must)) }
        let maybe = ordered.filter { $0.entry.section == .playIfPossible }.map(\.track)
        if !maybe.isEmpty { groups.append(ExportGroup(name: "Play if possible", tracks: maybe)) }
        self.groups = groups
    }

    /// "2027-03-14 Sarah wedding"
    public static func exportName(for event: BookingEvent) -> String {
        let type = (event.eventType ?? "event").replacingOccurrences(of: "_", with: " ")
        return safeName("\(event.eventDate) \(event.clientFirstName) \(type)")
    }

    /// Removes characters DJ software and file systems refuse (`/ : % \` and control characters).
    public static func safeName(_ raw: String) -> String {
        var out = ""
        for scalar in raw.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) { continue }
            switch scalar {
            case "/", ":", "\\", "%", "*", "?", "\"", "<", ">", "|": out.append(" ")
            default: out.unicodeScalars.append(scalar)
            }
        }
        let collapsed = out.split(separator: " ").joined(separator: " ")
        return collapsed.isEmpty ? "Untitled" : String(collapsed.prefix(120))
    }
}
