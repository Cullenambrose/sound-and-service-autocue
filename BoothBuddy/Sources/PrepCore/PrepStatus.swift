import Foundation

/// Body of `POST /api/autocue/v2/prep-status`.
public struct PrepStatusReport: Codable, Equatable, Sendable {
    public struct MissingSong: Codable, Equatable, Sendable {
        public var title: String
        public var artist: String?
        public var list: String
    }
    public struct DoNotPlayHit: Codable, Equatable, Sendable {
        public var title: String
        public var artist: String?
        public var reason: String?
    }

    public var bookingId: String
    public var matchedCount: Int
    public var missing: [MissingSong]
    public var doNotPlayHits: [DoNotPlayHit]
    public var exportName: String?
    public var exportTargets: [String]
    public var preparedAt: String
    /// 2.1: the feed's fingerprint for the plan this prep used. A stale one gets 409 plan_changed.
    public var planFingerprint: String?

    enum CodingKeys: String, CodingKey {
        case bookingId = "booking_id"
        case matchedCount = "matched_count"
        case missing
        case doNotPlayHits = "do_not_play_hits"
        case exportName = "export_name"
        case exportTargets = "export_targets"
        case preparedAt = "prepared_at"
        case planFingerprint = "plan_fingerprint"
    }

    public init(sheet: PrepSheet, exportName: String?, exportTargets: [ExportTarget], preparedAt: Date = Date()) {
        bookingId = sheet.event.bookingId
        matchedCount = sheet.readiness.found
        missing = sheet.missing.compactMap { entry in
            guard let song = entry.song else { return nil }
            let list = entry.section == .moments ? "moment" : entry.section.rawValue
            return MissingSong(title: String(song.title.prefix(300)), artist: song.artist.isEmpty ? nil : String(song.artist.prefix(300)), list: list)
        }
        doNotPlayHits = sheet.doNotPlayHits.map {
            DoNotPlayHit(title: String($0.song.title.prefix(300)), artist: $0.song.artist.isEmpty ? nil : String($0.song.artist.prefix(300)),
                         reason: "In your library")
        }
        self.exportName = exportName.map { String($0.prefix(200)) }
        self.exportTargets = exportTargets.map(\.rawValue)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.preparedAt = formatter.string(from: preparedAt)
        planFingerprint = sheet.event.validPlanFingerprint
    }
}
