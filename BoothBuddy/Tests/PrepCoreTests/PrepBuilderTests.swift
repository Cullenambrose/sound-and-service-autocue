import Foundation
import XCTest
@testable import PrepCore

final class PrepBuilderTests: XCTestCase {
    func sheet() throws -> PrepSheet { PrepBuilder.build(try Fixture.events().events[0], library: sampleLibrary()) }

    func testMomentsComeFirstInOrderWithTheirSongs() throws {
        let moments = try sheet().entries(in: .moments)
        XCTAssertEqual(moments.map { $0.moment?.title }, ["Grand entrance", "First dance", "Parent dances", "Cake cutting", "Last dance"])
        // Free-text moment song is parsed and matched.
        XCTAssertEqual(moments[0].song?.title, "Crazy in Love")
        XCTAssertEqual(moments[0].chosenTrack?.title, "Crazy In Love (Clean)")
        // Structured moment song wins over free text.
        XCTAssertEqual(moments[1].chosenTrack?.artist, "Elvis Presley")
        // Every big moment of the planner is listed (2.1), and one with no song picked yet stays on the list.
        XCTAssertNil(moments[2].song)
        XCTAssertEqual(try sheet().momentsWithoutSong.map { $0.moment?.title }, ["Parent dances", "Cake cutting", "Last dance"])
    }

    func testCleanEditsOnlyPrefersCleanFilesAndWarns() throws {
        let s = try sheet()
        let brightside = try XCTUnwrap(s.entries(in: .mustPlay).first { $0.song?.title == "Mr. Brightside" })
        XCTAssertEqual(brightside.chosenTrack?.path, "/Volumes/Gigs/Rock/Mr Brightside (Clean).mp3")
        if case let .found(_, alternatives, warnings) = brightside.outcome {
            XCTAssertEqual(alternatives.count, 1)
            XCTAssertTrue(warnings.isEmpty)
        } else { XCTFail("expected a match") }
        let yeah = try XCTUnwrap(s.entries(in: .mustPlay).first { $0.song?.title == "Yeah!" })
        if case let .found(choice, _, warnings) = yeah.outcome {
            XCTAssertTrue(choice.isExplicit)
            XCTAssertEqual(warnings, [.noCleanEdit])
        } else { XCTFail("expected a match") }
    }

    func testRequestedVersionIsPreferred() throws {
        let september = try XCTUnwrap(try sheet().entries(in: .mustPlay).first { $0.song?.title == "September" })
        XCTAssertEqual(september.chosenTrack?.path, "/Volumes/Gigs/Funk/September (Intro).m4a")
    }

    func testMissingAndDoNotPlay() throws {
        let s = try sheet()
        XCTAssertEqual(s.missing.map { $0.song?.title }, ["A Song Nobody Has"])
        XCTAssertFalse(s.isReady)
        XCTAssertEqual(s.doNotPlayHits.map(\.song.title), ["Cha Cha Slide"])
        XCTAssertEqual(s.readiness.found, 6)
        XCTAssertEqual(s.readiness.total, 7)
        XCTAssertFalse(s.exportOrder.contains { $0.track.title == "Cha Cha Slide" })
    }

    func testMustPlayOnDoNotPlayIsFlaggedAndLeftOut() {
        let song = Song(id: "x", title: "Cha Cha Slide", artist: "DJ Casper")
        let event = BookingEvent(bookingId: "b", eventDate: "2027-01-01", clientFirstName: "A", plannerStatus: .locked,
                                 music: Music(mustPlay: [song], doNotPlay: [song]))
        let sheet = PrepBuilder.build(event, library: sampleLibrary())
        XCTAssertTrue(sheet.entries(in: .mustPlay)[0].conflictsWithDoNotPlay)
        XCTAssertTrue(sheet.exportOrder.isEmpty)
    }

    func testExportOrderHasNoDuplicates() {
        let song = Song(id: "x", title: "Mr Brightside", artist: "The Killers")
        let event = BookingEvent(bookingId: "b", eventDate: "2027-01-01", clientFirstName: "A", plannerStatus: .locked,
                                 music: Music(mustPlay: [song, song], playIfPossible: [song]))
        XCTAssertEqual(PrepBuilder.build(event, library: sampleLibrary()).exportOrder.count, 1)
    }

    func testNearMatchesNeedConfirmation() {
        let index = LibraryIndex([track("Journey", "Don't Stop Believin' (Live 1981)")])
        let resolver = TrackResolver()
        let outcome = resolver.resolve(Song(title: "Don't Stop Believin'", artist: "Journey"), in: index)
        guard case let .maybe(candidates) = outcome else { return XCTFail("expected a close match") }
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(resolver.resolve(Song(title: "Something Else Entirely", artist: "Nobody"), in: index), .missing)
    }

    func testDjCanPickAnotherFile() throws {
        var s = try sheet()
        let entry = try XCTUnwrap(s.entries(in: .mustPlay).first { $0.song?.title == "Mr. Brightside" })
        let other = track("The Killers", "Mr Brightside")
        s.choose(other, for: entry.id)
        XCTAssertEqual(s.entries.first { $0.id == entry.id }?.chosenTrack, other)
        let missing = s.missing[0]
        s.choose(track("Invented Artist", "A Song Nobody Has (Radio)"), for: missing.id)
        XCTAssertTrue(s.missing.isEmpty)
        XCTAssertTrue(s.isReady)
    }

    func testMissingFileIsRankedLast() {
        let index = LibraryIndex([
            track("A", "Song", path: "/a/1.mp3", missing: true),
            track("A", "Song", path: "/a/2.mp3"),
        ])
        XCTAssertEqual(TrackResolver().resolve(Song(title: "Song", artist: "A"), in: index).choice?.path, "/a/2.mp3")
    }
}

final class MomentTextTests: XCTestCase {
    func testFallsBackToWholeTextWhenSplitFindsNothing() {
        let moment = Moment(id: "m", kind: "Last Dance", title: "Last dance", order: 1, songText: "Stand by me")
        let event = BookingEvent(bookingId: "b", eventDate: "2027-01-01", clientFirstName: "A", plannerStatus: .locked,
                                 music: Music(moments: [moment]))
        let library = LibraryIndex([track("Ben E. King", "Stand By Me")])
        let entry = PrepBuilder.build(event, library: library).entries[0]
        XCTAssertEqual(entry.chosenTrack?.artist, "Ben E. King")
        XCTAssertEqual(entry.song?.title, "Stand by me")
    }
}
