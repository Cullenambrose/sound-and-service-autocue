import Foundation
import XCTest
@testable import PrepCore

final class MatcherTests: XCTestCase {
    struct Cases: Decodable {
        struct Side: Decodable { let title: String; let artist: String }
        struct Case: Decodable { let id: String; let a: Side; let b: Side; let same_song: Bool }
        let cases: [Case]
    }

    /// The shared same-song cases pinned with the booking platform.
    func testSharedMatcherCases() throws {
        let cases = try JSONDecoder().decode(Cases.self, from: Fixture.data("matcher-cases"))
        XCTAssertEqual(cases.cases.count, 14)
        for c in cases.cases {
            XCTAssertEqual(SongMatcher.sameSong(title: c.a.title, artist: c.a.artist, otherTitle: c.b.title, otherArtist: c.b.artist),
                           c.same_song, c.id)
            XCTAssertEqual(SongMatcher.sameSong(title: c.b.title, artist: c.b.artist, otherTitle: c.a.title, otherArtist: c.a.artist),
                           c.same_song, "\(c.id) (reversed)")
        }
    }

    func testEditSuffixesAndRemixes() {
        XCTAssertTrue(SongMatcher.sameSong(title: "Hey Ya! - Radio Edit", artist: "OutKast", otherTitle: "Hey Ya!", otherArtist: "Outkast"))
        XCTAssertTrue(SongMatcher.sameSong(title: "Shout - Remastered 2011", artist: "The Isley Brothers", otherTitle: "Shout", otherArtist: "The Isley Brothers"))
        XCTAssertFalse(SongMatcher.sameSong(title: "Levels (Skrillex Remix)", artist: "Avicii", otherTitle: "Levels", otherArtist: "Avicii"))
        XCTAssertFalse(SongMatcher.sameSong(title: "Yellow (Live)", artist: "Coldplay", otherTitle: "Yellow", otherArtist: "Coldplay"))
        XCTAssertTrue(SongMatcher.sameSong(title: "Stay With Me", artist: "Sam Smith", otherTitle: "Stay With Me (Clean)", otherArtist: "Sam Smith"))
        XCTAssertTrue(SongMatcher.sameSong(title: "Old Town Road", artist: "Lil Nas X", otherTitle: "Old Town Road (Clean)", otherArtist: "Lil Nas X feat. Billy Ray Cyrus"))
    }

    func testRequestWithoutArtistMatchesTitle() {
        XCTAssertTrue(SongMatcher.sameSong(title: "At Last", artist: "", otherTitle: "At Last", otherArtist: "Etta James"))
        XCTAssertFalse(SongMatcher.sameSong(title: "", artist: "", otherTitle: "", otherArtist: ""))
    }

    func testVersionTags() {
        XCTAssertEqual(SongMatcher.versionTags(in: "Yeah! (Clean) [Short Edit]"), ["clean", "short", "edit", "short edit"])
        XCTAssertEqual(SongMatcher.versionTags(in: "Uptown Funk (Re-Drum)"), ["redrum"])
        XCTAssertEqual(SongMatcher.versionTags(in: "Love Story (Taylor's Version)"), [])
        XCTAssertEqual(SongMatcher.normalizeVersion("Short Edit"), "short edit")
    }

    func testSongTextParser() {
        XCTAssertEqual(SongTextParser.parse("Crazy in Love - Beyonce"), .init(title: "Crazy in Love", artist: "Beyonce"))
        XCTAssertEqual(SongTextParser.parse("\u{201C}At Last\u{201D} by Etta James"), .init(title: "At Last", artist: "Etta James"))
        XCTAssertEqual(SongTextParser.parse("Stand By Me"), .init(title: "Stand By Me", artist: nil))
        XCTAssertEqual(SongTextParser.parse("Shout by The Isley Brothers"), .init(title: "Shout", artist: "The Isley Brothers"))
        XCTAssertEqual(SongTextParser.parse("Stand By Me by Ben E. King"), .init(title: "Stand By Me", artist: "Ben E. King"))
        XCTAssertNil(SongTextParser.parse("   "))
    }
}
