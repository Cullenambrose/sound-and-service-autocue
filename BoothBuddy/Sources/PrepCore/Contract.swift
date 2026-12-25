import Foundation

/// Prep sync contract v2 (see `contracts/prep-sync-v2.md`). These types mirror the
/// booking platform's JSON exactly; the app never invents fields.
public enum PrepContract {
    public static let supportedMajor = 2
    public static let version = "2.1.0"

    /// Throws unless `version` has major `2`.
    public static func checkVersion(_ version: String) throws {
        let major = version.split(separator: ".").first.flatMap { Int($0) }
        guard major == supportedMajor else { throw PrepContractError.unsupportedVersion(version) }
    }

    public static func decoder() -> JSONDecoder { JSONDecoder() }
}

public enum PrepContractError: Error, Equatable, CustomStringConvertible {
    case unsupportedVersion(String)
    case invalid(String)

    public var description: String {
        switch self {
        case .unsupportedVersion(let v):
            return "The booking site sent music plans in format \(v). This version of Booth Buddy reads format 2. Update Booth Buddy, then try again."
        case .invalid(let why):
            return "The booking site sent a music plan Booth Buddy could not read (\(why))."
        }
    }
}

public struct EventsResponse: Codable, Equatable, Sendable {
    public var contractVersion: String
    public var generatedAt: String
    public var organization: Organization
    public var events: [BookingEvent]

    enum CodingKeys: String, CodingKey {
        case contractVersion = "contract_version"
        case generatedAt = "generated_at"
        case organization, events
    }

    /// Decodes and validates: right major version, non-empty titles, known statuses.
    public static func decode(_ data: Data) throws -> EventsResponse {
        struct VersionProbe: Decodable { let contract_version: String? }
        let probe = try? JSONDecoder().decode(VersionProbe.self, from: data)
        guard let version = probe?.contract_version else {
            throw PrepContractError.invalid("no format version")
        }
        try PrepContract.checkVersion(version)
        let response: EventsResponse
        do {
            response = try JSONDecoder().decode(EventsResponse.self, from: data)
        } catch {
            throw PrepContractError.invalid("unexpected shape")
        }
        try response.validate()
        return response
    }

    public func validate() throws {
        for event in events {
            guard LocalDate(event.eventDate) != nil else {
                throw PrepContractError.invalid("bad event date")
            }
            let songs = event.music.mustPlay + event.music.playIfPossible + event.music.doNotPlay
                + event.music.moments.compactMap(\.song)
            if songs.contains(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                throw PrepContractError.invalid("a song with no title")
            }
        }
    }
}

public struct Organization: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public enum PlannerStatus: String, Codable, Sendable, CaseIterable {
    case draft, inProgress = "in_progress", submitted, confirmed, locked

    /// Crates may be written into the DJ software only once the client has confirmed.
    public var allowsCrateWrites: Bool { self == .confirmed || self == .locked }

    public var label: String {
        switch self {
        case .draft: return "Not started"
        case .inProgress: return "Client is planning"
        case .submitted: return "Waiting for your review"
        case .confirmed: return "Confirmed"
        case .locked: return "Locked"
        }
    }
}

public struct BookingEvent: Codable, Equatable, Sendable, Identifiable {
    public var bookingId: String
    public var eventDate: String
    public var timezone: String
    public var startTime: String?
    public var durationHours: Double?
    public var eventType: String?
    public var clientFirstName: String
    public var plannerStatus: PlannerStatus?
    public var planUpdatedAt: String?
    public var music: Music
    public var preferences: Preferences?
    /// 2.1: fingerprint of the plan this feed describes; sent back with the prep report.
    public var planFingerprint: String?
    /// 2.1: the last prep report the site has for this gig, from any of the DJ's Macs.
    public var lastPrep: LastPrep?
    /// 2.1: true when the client changed the plan after that prep.
    public var changedSinceLastPrep: Bool?
    /// 2.1: what changed since that prep.
    public var changesSinceLastPrep: PlanChanges?

    public var id: String { bookingId }

    enum CodingKeys: String, CodingKey {
        case bookingId = "booking_id"
        case eventDate = "event_date"
        case timezone
        case startTime = "start_time"
        case durationHours = "duration_hours"
        case eventType = "event_type"
        case clientFirstName = "client_first_name"
        case plannerStatus = "planner_status"
        case planUpdatedAt = "plan_updated_at"
        case music, preferences
        case planFingerprint = "plan_fingerprint"
        case lastPrep = "last_prep"
        case changedSinceLastPrep = "changed_since_last_prep"
        case changesSinceLastPrep = "changes_since_last_prep"
    }

    public init(bookingId: String, eventDate: String, timezone: String = "America/Los_Angeles",
                startTime: String? = nil, durationHours: Double? = nil, eventType: String? = nil,
                clientFirstName: String, plannerStatus: PlannerStatus?, planUpdatedAt: String? = nil,
                music: Music, preferences: Preferences? = nil, planFingerprint: String? = nil,
                lastPrep: LastPrep? = nil, changedSinceLastPrep: Bool? = nil, changesSinceLastPrep: PlanChanges? = nil) {
        self.bookingId = bookingId; self.eventDate = eventDate; self.timezone = timezone
        self.startTime = startTime; self.durationHours = durationHours; self.eventType = eventType
        self.clientFirstName = clientFirstName; self.plannerStatus = plannerStatus
        self.planUpdatedAt = planUpdatedAt; self.music = music; self.preferences = preferences
        self.planFingerprint = planFingerprint; self.lastPrep = lastPrep
        self.changedSinceLastPrep = changedSinceLastPrep; self.changesSinceLastPrep = changesSinceLastPrep
    }

    /// The client changed the plan since this gig was last prepped (false on a 2.0 site).
    public var planChangedSinceLastPrep: Bool { changedSinceLastPrep ?? false }

    /// "The client changed the plan since your last prep: put 1 song on do not play and added 2 songs."
    public var planChangeSummary: String? {
        guard planChangedSinceLastPrep else { return nil }
        guard let changes = changesSinceLastPrep, let line = changes.summary else {
            return "The client changed the plan since your last prep."
        }
        return "The client changed the plan since your last prep: \(line)."
    }

    /// Sent back with the prep report only when it has the shape the site gives (16 lowercase hex).
    public var validPlanFingerprint: String? {
        guard let fp = planFingerprint, fp.count == 16, fp.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else { return nil }
        return fp
    }

    public var canWriteCrates: Bool { plannerStatus?.allowsCrateWrites ?? false }

    /// "Sarah, wedding" style name used in the app and in export names.
    public var displayTitle: String {
        let type = (eventType ?? "event").replacingOccurrences(of: "_", with: " ")
        return "\(clientFirstName), \(type)"
    }
}

/// 2.1: the site's last stored prep report for a gig.
public struct LastPrep: Codable, Equatable, Sendable {
    public var preparedAt: String?
    public var matchedCount: Int
    public var missingCount: Int
    public var exportName: String?
    public var deviceName: String?

    enum CodingKeys: String, CodingKey {
        case preparedAt = "prepared_at", matchedCount = "matched_count", missingCount = "missing_count"
        case exportName = "export_name", deviceName = "device_name"
    }

    public init(preparedAt: String? = nil, matchedCount: Int, missingCount: Int, exportName: String? = nil, deviceName: String? = nil) {
        self.preparedAt = preparedAt; self.matchedCount = matchedCount; self.missingCount = missingCount
        self.exportName = exportName; self.deviceName = deviceName
    }

    /// "38 of 41 songs found on Studio Mac"
    public var summary: String {
        let total = matchedCount + missingCount
        let found = missingCount == 0 ? "All \(total) \(total == 1 ? "song" : "songs") found" : "\(matchedCount) of \(total) songs found"
        return deviceName.map { "\(found) on \($0)" } ?? found
    }
}

/// 2.1: one song added, removed or moved since the last prep. `list` is do_not_play, moment,
/// timeline, must_play or maybe; `label` is "Artist - Title".
public struct PlanChange: Codable, Equatable, Sendable {
    public var list: String
    public var label: String
    public var from: String?
    public init(list: String, label: String, from: String? = nil) { self.list = list; self.label = label; self.from = from }
}

public struct PlanChanges: Codable, Equatable, Sendable {
    public var added: [PlanChange]
    public var removed: [PlanChange]
    public var moved: [PlanChange]

    public init(added: [PlanChange] = [], removed: [PlanChange] = [], moved: [PlanChange] = []) {
        self.added = added; self.removed = removed; self.moved = moved
    }

    public var count: Int { added.count + removed.count + moved.count }

    /// Songs that are now on do not play, worst first in every summary.
    public var nowDoNotPlay: [PlanChange] { (moved + added).filter { $0.list == "do_not_play" } }

    /// "put 1 song on do not play, added 2 songs and took off 1 song", worded like the DJ's booking page.
    public var summary: String? {
        func n(_ count: Int) -> String { "\(count) \(count == 1 ? "song" : "songs")" }
        var parts: [String] = []
        let dnp = nowDoNotPlay.count
        if dnp > 0 { parts.append("put \(n(dnp)) on do not play") }
        let addedOther = added.filter { $0.list != "do_not_play" }.count
        let movedOther = moved.filter { $0.list != "do_not_play" }.count
        if addedOther > 0 { parts.append("added \(n(addedOther))") }
        if movedOther > 0 { parts.append("moved \(n(movedOther)) to another list") }
        if !removed.isEmpty { parts.append("took off \(n(removed.count))") }
        guard let last = parts.last else { return nil }
        return parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
    }
}

public struct Music: Codable, Equatable, Sendable {
    public var mustPlay: [Song]
    public var playIfPossible: [Song]
    public var doNotPlay: [Song]
    public var moments: [Moment]

    enum CodingKeys: String, CodingKey {
        case mustPlay = "must_play"
        case playIfPossible = "play_if_possible"
        case doNotPlay = "do_not_play"
        case moments
    }

    public init(mustPlay: [Song] = [], playIfPossible: [Song] = [], doNotPlay: [Song] = [], moments: [Moment] = []) {
        self.mustPlay = mustPlay; self.playIfPossible = playIfPossible
        self.doNotPlay = doNotPlay; self.moments = moments
    }

    public var isEmpty: Bool {
        mustPlay.isEmpty && playIfPossible.isEmpty && doNotPlay.isEmpty && moments.isEmpty
    }
}

public struct Song: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var version: String?
    public var moment: String?
    public var notes: String?
    public var explicit: Bool?

    public init(id: String = UUID().uuidString, title: String, artist: String, version: String? = nil,
                moment: String? = nil, notes: String? = nil, explicit: Bool? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.version = version
        self.moment = moment; self.notes = notes; self.explicit = explicit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        version = try c.decodeIfPresent(String.self, forKey: .version)
        moment = try c.decodeIfPresent(String.self, forKey: .moment)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        explicit = try c.decodeIfPresent(Bool.self, forKey: .explicit)
    }

    public var displayName: String { artist.isEmpty ? title : "\(title) by \(artist)" }
}

public struct SongCue: Codable, Equatable, Sendable {
    public enum Fade: String, Codable, Sendable { case full, fade, cut }
    public var version: String?
    public var fade: Fade?
    public var seconds: Double?
    public init(version: String? = nil, fade: Fade? = nil, seconds: Double? = nil) {
        self.version = version; self.fade = fade; self.seconds = seconds
    }
}

public struct Moment: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: String?
    public var title: String
    public var time: String?
    public var order: Int
    public var song: Song?
    public var songText: String?
    public var cue: SongCue?
    public var notes: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, time, order, song
        case songText = "song_text"
        case cue, notes
    }

    public init(id: String, kind: String? = nil, title: String, time: String? = nil, order: Int,
                song: Song? = nil, songText: String? = nil, cue: SongCue? = nil, notes: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.time = time; self.order = order
        self.song = song; self.songText = songText; self.cue = cue; self.notes = notes
    }

    /// The song to look for: the structured song when the client picked one,
    /// otherwise the free text parsed as "Title - Artist" / "Title by Artist".
    public var requestedSong: Song? { requestedSongCandidates.first }

    /// The parsed reading first; when the text had a separator, the whole text as a title
    /// second (so "Stand by me" still finds the song if "by" was part of the title).
    public var requestedSongCandidates: [Song] {
        if let song { return [song] }
        guard let text = songText, let parsed = SongTextParser.parse(text) else { return [] }
        var songs = [Song(id: "moment-\(id)", title: parsed.title, artist: parsed.artist ?? "",
                          version: cue?.version, moment: kind)]
        let whole = SongTextParser.unquote(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if parsed.artist != nil, whole != parsed.title {
            songs.append(Song(id: "moment-\(id)", title: whole, artist: "", version: cue?.version, moment: kind))
        }
        return songs
    }
}

public struct PlaylistLink: Codable, Equatable, Sendable {
    public var url: String
    public var label: String?
}

public struct Preferences: Codable, Equatable, Sendable {
    public enum GuestRequestPolicy: String, Codable, Sendable {
        case djDiscretion = "dj_discretion", onlyFromList = "only_from_list", noRequests = "no_requests"
    }
    public enum GenreLevel: String, Codable, Sendable { case never, some, lots }

    public var cleanEditsOnly: Bool
    public var guestRequestPolicy: GuestRequestPolicy
    public var genres: [String: GenreLevel]
    public var playlistLinks: [PlaylistLink]
    public var notes: String?

    enum CodingKeys: String, CodingKey {
        case cleanEditsOnly = "clean_edits_only"
        case guestRequestPolicy = "guest_request_policy"
        case genres
        case playlistLinks = "playlist_links"
        case notes
    }

    public init(cleanEditsOnly: Bool = false, guestRequestPolicy: GuestRequestPolicy = .djDiscretion,
                genres: [String: GenreLevel] = [:], playlistLinks: [PlaylistLink] = [], notes: String? = nil) {
        self.cleanEditsOnly = cleanEditsOnly; self.guestRequestPolicy = guestRequestPolicy
        self.genres = genres; self.playlistLinks = playlistLinks; self.notes = notes
    }
}
