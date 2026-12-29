import XCTest
import LibraryImport
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import PrepCore

final class DjayProExporterTests: XCTestCase {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var root: URL { temp.appendingPathComponent("Master Music") }
    var plan: ExportPlan!

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        plan = ExportPlan(sheet: PrepBuilder.build(try Fixture.events().events[0], library: sampleLibrary()))
        plan.all = ["A & B #1.mp3", "Lost.wav", "Second.mp3"].map {
            LibraryTrack(path: root.appendingPathComponent($0).path, title: $0, artist: "Aria", source: .djayPro)
        }
        plan.groups = [ExportGroup(name: "Dance", tracks: plan.all)]
        for i in [0, 2] { try Data().write(to: URL(fileURLWithPath: plan.all[i].path)) }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: temp) }

    func testPairAndVerification() throws {
        let report = try DjayProExporter.export(plan, masterMusic: root, to: temp)
        XCTAssertEqual(report.matchedCount, 2)
        XCTAssertEqual(report.missingCount, 1)
        XCTAssertEqual(report.files.map(\.pathExtension), ["m3u8", "xml"])
        let paths = try String(contentsOf: report.files[0], encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        XCTAssertEqual(paths.map(String.init), [plan.all[0].path, plan.all[2].path])
        let xml = try XMLDocument(data: Data(contentsOf: report.files[1]))
        XCTAssertEqual(xml.rootElement()?.name, "DJ_PLAYLISTS")
        XCTAssertEqual(try xml.nodes(forXPath: "//COLLECTION/TRACK/@Location").compactMap(\.stringValue),
                       paths.map { RekordboxXMLWriter.fileURL(String($0)) })
        XCTAssertEqual(try xml.nodes(forXPath: "//NODE[@Name='Dance']/TRACK/@Key").compactMap(\.stringValue), ["1", "2"])
    }

    func testReimportEitherExportPreservesWholeSetOrder() async throws {
        let report = try DjayProExporter.export(plan, masterMusic: root, to: temp)
        let reader = DjayProLibraryReader(masterMusic: root)
        XCTAssertEqual(report.files.count, 2)
        for file in report.files {
            let imported = try await reader.read(file)
            XCTAssertTrue(imported.missing.isEmpty)
            XCTAssertEqual(imported.matched.map(\.path), [plan.all[0].path, plan.all[2].path])
            XCTAssertEqual(imported.entries.map(\.strategy), [.exactPath, .exactPath])
        }
    }

    func testPreserveEitherFileAndExplicitReplacement() throws {
        let base = temp.appendingPathComponent(plan.name)
        let xml = base.appendingPathExtension("xml")
        let m3u = base.appendingPathExtension("m3u8")
        let original = Data("keep".utf8)
        try original.write(to: xml)
        XCTAssertThrowsError(try DjayProExporter.export(plan, masterMusic: root, to: temp))
        XCTAssertFalse(FileManager.default.fileExists(atPath: m3u.path))
        XCTAssertEqual(try Data(contentsOf: xml), original)
        try original.write(to: m3u)
        XCTAssertThrowsError(try DjayProExporter.export(plan, masterMusic: root, to: temp))
        XCTAssertEqual(try Data(contentsOf: m3u), original)
        _ = try DjayProExporter.export(plan, masterMusic: root, to: temp, overwrite: true)
        XCTAssertNotEqual(try Data(contentsOf: xml), original)
        XCTAssertNotEqual(try Data(contentsOf: m3u), original)
    }

    func testNoOutputForMissingAndEscapedPaths() throws {
        let outside = temp.appendingPathComponent("other.mp3")
        try Data().write(to: outside)
        let link = root.appendingPathComponent("link.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        plan.all[0].path = outside.path
        plan.all[2].path = link.path
        let report = try DjayProExporter.export(plan, masterMusic: root, to: temp)
        XCTAssertTrue(report.files.isEmpty)
        XCTAssertEqual(report.missingCount, 3)
    }
}
