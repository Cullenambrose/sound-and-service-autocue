import Foundation
import XCTest
@testable import LibraryImport
@testable import PrepCore

final class LibraryImportTests: XCTestCase {
    func seratoTrack(_ fields: [(String, String)], missing: Bool = false) -> [UInt8] {
        var payload: [UInt8] = []
        for (tag, value) in fields { payload += SeratoTLV.encode(tag, SeratoTLV.text(value)) }
        payload += SeratoTLV.encode("bmis", [missing ? 1 : 0])
        payload += SeratoTLV.encode("uadd", [0, 0, 0, 1])
        return SeratoTLV.encode("otrk", payload)
    }

    func testReadsSeratoDatabase() throws {
        var bytes = SeratoTLV.encode("vrsn", SeratoTLV.text("2.0/Serato Scratch LIVE Database"))
        bytes += seratoTrack([("ttyp", "mp3"), ("pfil", "Users/dj/Music/Usher - Yeah! (Clean).mp3"), ("tsng", "Yeah! (Clean)"),
                              ("tart", "Usher feat. Lil Jon"), ("tbpm", "105.00"), ("tkey", "Gm"), ("tlen", "04:10.50"), ("tgen", "Hip Hop")])
        bytes += seratoTrack([("pfil", "Pop/Untagged Artist - Untagged Song.mp3")], missing: true)
        bytes += SeratoTLV.encode("otrk", [1, 2])   // damaged record is skipped
        let tracks = try SeratoDatabaseReader.read(bytes, volumeRoot: "/")
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[0].path, "/Users/dj/Music/Usher - Yeah! (Clean).mp3")
        XCTAssertEqual(tracks[0].artist, "Usher feat. Lil Jon")
        XCTAssertEqual(tracks[0].bpm, 105)
        XCTAssertEqual(tracks[0].durationSeconds ?? 0, 250.5, accuracy: 0.01)
        XCTAssertTrue(tracks[0].isClean)
        // Falls back to the file name when Serato has no tags.
        XCTAssertEqual(tracks[1].title, "Untagged Song")
        XCTAssertEqual(tracks[1].artist, "Untagged Artist")
        XCTAssertTrue(tracks[1].isMissing)
        let external = try SeratoDatabaseReader.read(bytes, volumeRoot: "/Volumes/Gigs")
        XCTAssertEqual(external[1].path, "/Volumes/Gigs/Pop/Untagged Artist - Untagged Song.mp3")
    }

    func testRefusesNonSeratoFiles() {
        XCTAssertThrowsError(try SeratoDatabaseReader.read(SeratoTLV.encode("vrsn", SeratoTLV.text("hello")), volumeRoot: "/"))
        XCTAssertThrowsError(try SeratoDatabaseReader.read(Array("not a database".utf8), volumeRoot: "/"))
    }

    func testFilenameParser() {
        XCTAssertEqual(FilenameTrackParser.parse(fileName: "01 - Usher - Yeah! (Clean).mp3"), .init(title: "Yeah! (Clean)", artist: "Usher"))
        XCTAssertEqual(FilenameTrackParser.parse(fileName: "U2 - One.mp3"), .init(title: "One", artist: "U2"))
        XCTAssertEqual(FilenameTrackParser.parse(fileName: "07 At Last.m4a"), .init(title: "At Last", artist: nil))
        XCTAssertEqual(FilenameTrackParser.parse(fileName: "Daft_Punk - One More Time.flac"), .init(title: "One More Time", artist: "Daft Punk"))
    }

    func testReadsRekordboxCollection() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <DJ_PLAYLISTS Version="1.0.0"><PRODUCT Name="rekordbox"/>
        <COLLECTION Entries="2">
          <TRACK TrackID="1" Name="Mr. Brightside" Artist="The Killers" AverageBpm="148.00" Tonality="Db" TotalTime="222" Location="file://localhost/Volumes/Gigs/Rock/Mr%20Brightside.mp3"/>
          <TRACK TrackID="2" Name="" Artist="" Location="file://localhost/Users/dj/Music/Earth,%20Wind%20&amp;%20Fire%20-%20September.mp3"/>
        </COLLECTION>
        <PLAYLISTS><NODE Type="0" Name="ROOT"><NODE Name="x" Type="1"><TRACK Key="1"/></NODE></NODE></PLAYLISTS>
        </DJ_PLAYLISTS>
        """
        let tracks = try RekordboxCollectionReader.read(Data(xml.utf8))
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[0].path, "/Volumes/Gigs/Rock/Mr Brightside.mp3")
        XCTAssertEqual(tracks[0].bpm, 148)
        XCTAssertEqual(tracks[1].title, "September")
        XCTAssertEqual(tracks[1].artist, "Earth, Wind & Fire")
        XCTAssertThrowsError(try RekordboxCollectionReader.read(Data("<plist/>".utf8)))
    }

    func testFolderScanSkipsSeratoAndHiddenFiles() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("bb-scan-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: root) }
        for path in ["Pop/Usher - Yeah! (Clean).mp3", "Pop/.hidden.mp3", "_Serato_/x.mp3", "notes.txt", "Funk/September.M4A"] {
            let full = root + "/" + path
            try fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: full, contents: Data())
        }
        let tracks = await FolderScanner().scan(root)
        XCTAssertEqual(tracks.map(\.title), ["September", "Yeah! (Clean)"])
        XCTAssertEqual(tracks[1].artist, "Usher")
    }
}
