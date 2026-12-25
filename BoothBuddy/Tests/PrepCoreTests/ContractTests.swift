import Foundation
import XCTest
@testable import PrepCore

final class ContractTests: XCTestCase {
    func testDecodesFixture() throws {
        let response = try Fixture.events()
        XCTAssertEqual(response.contractVersion, "2.1.0")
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

    func testReadsPlanChangesSinceLastPrep() throws {
        let response = try Fixture.events()
        let sarah = response.events[0]
        XCTAssertEqual(sarah.planFingerprint, "489470a1b8abbd72")
        XCTAssertEqual(sarah.validPlanFingerprint, "489470a1b8abbd72")
        XCTAssertEqual(sarah.lastPrep, LastPrep(preparedAt: "2027-03-08T20:00:00.000Z", matchedCount: 6, missingCount: 1,
                                                exportName: "2027-03-14 Sarah wedding", deviceName: "Studio Mac"))
        XCTAssertEqual(sarah.lastPrep?.summary, "6 of 7 songs found on Studio Mac")
        XCTAssertTrue(sarah.planChangedSinceLastPrep)
        XCTAssertEqual(sarah.changesSinceLastPrep?.added, [PlanChange(list: "maybe", label: "Mark Ronson ft. Bruno Mars - Uptown Funk")])
        XCTAssertEqual(sarah.planChangeSummary, "The client changed the plan since your last prep: added 1 song.")
        let jordan = response.events[1]
        XCTAssertNil(jordan.lastPrep)
        XCTAssertFalse(jordan.planChangedSinceLastPrep)
        XCTAssertNil(jordan.planChangeSummary)
        // Moments come in the planner's order, every big moment even before the client picks a song.
        XCTAssertEqual(sarah.music.moments.map(\.title), ["Grand entrance", "First dance", "Parent dances", "Cake cutting", "Last dance"])
        XCTAssertEqual(sarah.music.moments.map(\.order), [1, 2, 3, 4, 5])
    }

    func testAcceptsA20FeedWithoutTheNewFields() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("events-response")) as? [String: Any])
        object["contract_version"] = "2.0.0"
        var events = try XCTUnwrap(object["events"] as? [[String: Any]])
        for i in events.indices {
            for key in ["plan_fingerprint", "last_prep", "changed_since_last_prep", "changes_since_last_prep"] { events[i].removeValue(forKey: key) }
        }
        object["events"] = events
        let response = try EventsResponse.decode(JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(response.events[0].planChangedSinceLastPrep)
        XCTAssertNil(response.events[0].validPlanFingerprint)
        let sheet = PrepBuilder.build(response.events[0], library: sampleLibrary())
        let report = PrepStatusReport(sheet: sheet, exportName: nil, exportTargets: [])
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]).keys
        XCTAssertFalse(keys.contains("plan_fingerprint"), "no fingerprint is sent to a 2.0 site")
    }

    func testChangeSummaryPutsDoNotPlayFirst() {
        let changes = PlanChanges(added: [PlanChange(list: "maybe", label: "a"), PlanChange(list: "maybe", label: "b")],
                                  removed: [PlanChange(list: "must_play", label: "c")],
                                  moved: [PlanChange(list: "do_not_play", label: "d", from: "must_play")])
        XCTAssertEqual(changes.summary, "put 1 song on do not play, added 2 songs and took off 1 song")
        XCTAssertEqual(changes.nowDoNotPlay.map(\.label), ["d"])
        XCTAssertNil(PlanChanges().summary)
        var event = BookingEvent(bookingId: "b", eventDate: "2027-01-01", clientFirstName: "A", plannerStatus: .locked, music: Music(),
                                 planFingerprint: "NOT-HEX-0000000", changedSinceLastPrep: true)
        XCTAssertNil(event.validPlanFingerprint)
        XCTAssertEqual(event.planChangeSummary, "The client changed the plan since your last prep.")
        event.changesSinceLastPrep = changes
        XCTAssertEqual(event.planChangeSummary, "The client changed the plan since your last prep: put 1 song on do not play, added 2 songs and took off 1 song.")
    }

    func testRefusesOtherMajorVersions() throws {
        var json = String(decoding: try Fixture.data("events-response"), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"2.1.0\"", with: "\"3.0.0\"")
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
        XCTAssertEqual(Set(object.keys), ["booking_id", "matched_count", "missing", "do_not_play_hits", "export_name", "export_targets", "prepared_at", "plan_fingerprint"])
        XCTAssertEqual(object["plan_fingerprint"] as? String, "489470a1b8abbd72")
        XCTAssertEqual(object["export_targets"] as? [String], ["serato", "m3u"])
        XCTAssertEqual(object["prepared_at"] as? String, "2027-03-12T10:00:00.000Z")
        let missing = try XCTUnwrap(object["missing"] as? [[String: Any]])
        XCTAssertTrue(missing.contains { $0["title"] as? String == "A Song Nobody Has" && $0["list"] as? String == "must_play" })
        let hits = try XCTUnwrap(object["do_not_play_hits"] as? [[String: Any]])
        XCTAssertEqual(hits.first?["title"] as? String, "Cha Cha Slide")
    }
}
