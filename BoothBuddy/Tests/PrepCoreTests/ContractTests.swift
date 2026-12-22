import Foundation
import XCTest
@testable import PrepCore

final class ContractTests: XCTestCase {
    func testDecodesFixture() throws {
        let response = try Fixture.events()
        XCTAssertEqual(response.contractVersion, "2.0.0")
        XCTAssertEqual(response.organization.name, "Example DJ Co")
        XCTAssertEqual(response.events.count, 2)
        let sarah = response.events[0]
        XCTAssertEqual(sarah.plannerStatus, .locked)
        XCTAssertTrue(sarah.canWriteCrates)
        XCTAssertEqual(sarah.music.mustPlay.count, 4)
        XCTAssertEqual(sarah.music.moments[1].song?.title, "Can't Help Falling in Love")
        XCTAssertEqual(sarah.music.moments[0].cue?.fade, .cut)
        XCTAssertEqual(sarah.preferences?.cleanEditsOnly, true)
        XCTAssertEqual(sarah.preferences?.genres["Country"], .never)
        XCTAssertEqual(sarah.displayTitle, "Sarah, wedding")
        XCTAssertFalse(response.events[1].canWriteCrates)
        XCTAssertNil(response.events[1].preferences)
    }

    func testRefusesOtherMajorVersions() throws {
        var json = String(decoding: try Fixture.data("events-response"), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"2.0.0\"", with: "\"3.0.0\"")
        XCTAssertThrowsError(try EventsResponse.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? PrepContractError, .unsupportedVersion("3.0.0"))
        }
        XCTAssertThrowsError(try EventsResponse.decode(Data("{\"events\":[]}".utf8)))
        XCTAssertNoThrow(try PrepContract.checkVersion("2.4.1"))
    }

    func testRefusesSongsWithoutTitlesAndBadDates() throws {
        let base = String(decoding: try Fixture.data("events-response"), as: UTF8.self)
        let noTitle = base.replacingOccurrences(of: "\"title\": \"Cha Cha Slide\"", with: "\"title\": \"  \"")
        XCTAssertThrowsError(try EventsResponse.decode(Data(noTitle.utf8)))
        let badDate = base.replacingOccurrences(of: "2027-04-02", with: "2027-02-30")
        XCTAssertThrowsError(try EventsResponse.decode(Data(badDate.utf8)))
    }

    func testOnlyConfirmedOrLockedPlansAllowCrates() {
        XCTAssertEqual(PlannerStatus.allCases.filter(\.allowsCrateWrites), [.confirmed, .locked])
    }

    func testLocalDateUsesEventTimeZone() throws {
        // 05:00 UTC on Dec 23 is still Dec 22 in Los Angeles.
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-23T05:00:00Z"))
        XCTAssertEqual(LocalDate.today(in: "America/Los_Angeles", now: now).description, "2026-12-22")
        XCTAssertEqual(LocalDate.today(in: "UTC", now: now).description, "2026-12-23")
        let event = BookingEvent(bookingId: "b", eventDate: "2026-12-23", clientFirstName: "A", plannerStatus: nil, music: Music())
        XCTAssertEqual(event.daysUntil(now: now), 1)
        XCTAssertNil(LocalDate("2026-13-01"))
        XCTAssertNil(LocalDate("26-1-1"))
    }

    func testPrepStatusEncodesContractKeys() throws {
        let event = try Fixture.events().events[0]
        let sheet = PrepBuilder.build(event, library: sampleLibrary())
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-03-12T10:00:00Z"))
        let report = PrepStatusReport(sheet: sheet, exportName: "2027-03-14 Sarah wedding", exportTargets: [.serato, .m3u], preparedAt: date)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["booking_id", "matched_count", "missing", "do_not_play_hits", "export_name", "export_targets", "prepared_at"])
        XCTAssertEqual(object["export_targets"] as? [String], ["serato", "m3u"])
        XCTAssertEqual(object["prepared_at"] as? String, "2027-03-12T10:00:00.000Z")
        let missing = try XCTUnwrap(object["missing"] as? [[String: Any]])
        XCTAssertTrue(missing.contains { $0["title"] as? String == "A Song Nobody Has" && $0["list"] as? String == "must_play" })
        let hits = try XCTUnwrap(object["do_not_play_hits"] as? [[String: Any]])
        XCTAssertEqual(hits.first?["title"] as? String, "Cha Cha Slide")
    }
}
