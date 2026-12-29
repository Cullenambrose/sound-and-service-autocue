import XCTest
import PrepCore
import LibraryImport

final class DjayProLibraryReaderTests: XCTestCase {
    private let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var root: URL { temp.appendingPathComponent("Master Music", isDirectory: true) }
    private var song: URL { root.appendingPathComponent("Pop/Aria - Sunrise #1.mp3") }
    private var reader: DjayProLibraryReader { DjayProLibraryReader(masterMusic: root) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: song.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("audio fixture".utf8).write(to: song)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: temp) }

    private func read(_ text: String, _ ext: String) async throws -> DjayProLibraryReader.Report {
        let url = temp.appendingPathComponent("Crate Hackers.\(ext)")
        try Data(text.utf8).write(to: url)
        return try await reader.read(url)
    }

    func testCSV() async throws {
        let report = try await read("\u{feff}aRTist,TITLE,bPm,Key,Duration,File Location\r\nAria,\"Sun, Rise\",123.5,8A,03:14,\(song.absoluteString)\r\nÁria,Sunrise 1,,,,\r\nUnknown,Lost,,,,", "CSV")
        XCTAssertEqual(report.entries.map(\.strategy), [.exactPath, .artistTitle, nil])
        let first = try XCTUnwrap(report.matched.first)
        XCTAssertEqual(first.source, .djayPro)
        XCTAssertEqual(first.title, "Sun, Rise")
        XCTAssertEqual(first.durationSeconds, 194)
        XCTAssertEqual(first.key, "8A")
        XCTAssertEqual(first.bpm, 123.5)
        XCTAssertEqual(report.missing.first?.track.title, "Lost")
        XCTAssertNotNil(report.missing.first?.missingReason)
        XCTAssertNil(report.missing.first?.resolvedURL)
    }

    func testM3UPaths() async throws {
        let report = try await read("""
        #EXTM3U
        #EXTINF:201,Aria - Sunrise, Live
        \(song.path)
        \(song.absoluteString)
        Master Music/Pop/\(song.lastPathComponent)
        Pop/\(song.lastPathComponent)
        \(song.lastPathComponent)
        /Volumes/Crate Hackers/Master Music/\(song.lastPathComponent)
        Missing.wav
        """, "m3u8")
        XCTAssertEqual(report.entries.map(\.strategy), [.exactPath, .exactPath, .exactPath, .exactPath, .filename, .filename, nil])
        XCTAssertEqual(report.matched.first?.title, "Sunrise, Live")
        XCTAssertEqual(report.matched.first?.durationSeconds, 201)
        XCTAssertEqual(Set(report.matched.map(\.path)), [song.path])
        XCTAssertEqual(report.missing.count, 1)
    }

    func testScanAndAmbiguity() async throws {
        let other = root.appendingPathComponent(song.lastPathComponent)
        try Data().write(to: other)
        let outside = temp.appendingPathComponent("Other.mp3")
        try Data().write(to: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.mp3"), withDestinationURL: outside)
        let tracks = try await reader.scan()
        XCTAssertEqual(tracks.count, 2)
        let report = try await read("old/\(song.lastPathComponent)\n\(outside.path)", "m3u")
        XCTAssertEqual(report.missing.count, 2)
        XCTAssertEqual(report.missing.first?.missingReason, "Multiple local matches")
    }

    func testXMLCollectionAndPlaylistOrder() async throws {
        let collection = """
        <COLLECTION><TRACK TrackID="1" Name="Lost" Location="missing.wav"/>
        <TRACK TrackID="2" Name="A &amp; B" Tonality="4A" Location="\(RekordboxXMLWriter.fileURL(song.path))"/></COLLECTION>
        """
        let plain = try await read("<DJ_PLAYLISTS>\(collection)</DJ_PLAYLISTS>", "xml")
        XCTAssertEqual(plain.entries.map(\.strategy), [nil, .exactPath])
        let playlist = try await read("""
        <DJ_PLAYLISTS>\(collection)<PLAYLISTS><NODE Type="1"><TRACK Key="2"/><TRACK Key="1"/>
        <TRACK Key="2"/><TRACK Key="999"/></NODE></PLAYLISTS></DJ_PLAYLISTS>
        """, "xml")
        XCTAssertEqual(playlist.entries.map(\.strategy), [.exactPath, nil, .exactPath, nil])
        XCTAssertEqual(playlist.matched.first?.title, "A & B")
        XCTAssertEqual(playlist.matched.first?.key, "4A")
    }
}
