import Foundation
import XCTest
@testable import PrepCore

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    static func events() throws -> EventsResponse { try EventsResponse.decode(data("events-response")) }
}

func track(_ artist: String, _ title: String, path: String? = nil, comment: String? = nil, missing: Bool = false) -> LibraryTrack {
    LibraryTrack(path: path ?? "/Users/dj/Music/\(artist) - \(title).mp3", title: title, artist: artist,
                 durationSeconds: 200, comment: comment, source: .serato, isMissing: missing)
}

/// A small library that covers the fixture booking.
func sampleLibrary() -> LibraryIndex {
    LibraryIndex([
        track("The Killers", "Mr Brightside"),
        track("The Killers", "Mr. Brightside (Clean)", path: "/Volumes/Gigs/Rock/Mr Brightside (Clean).mp3"),
        track("Earth, Wind & Fire", "September (Intro)", path: "/Volumes/Gigs/Funk/September (Intro).m4a"),
        track("Earth, Wind & Fire", "September", path: "/Volumes/Gigs/Funk/September.mp3"),
        track("Usher", "Yeah! (Dirty)", path: "/Users/dj/Music/Usher - Yeah! (Dirty).mp3"),
        track("Mark Ronson", "Uptown Funk (Clean)"),
        track("DJ Casper", "Cha Cha Slide"),
        track("Beyonce", "Crazy In Love (Clean)"),
        track("Elvis Presley", "Can't Help Falling In Love"),
    ])
}
