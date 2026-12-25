import Foundation
import XCTest
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import PrepCore

final class ExportTests: XCTestCase {
    func plan() throws -> (PrepSheet, ExportPlan) {
        let sheet = PrepBuilder.build(try Fixture.events().events[0], library: sampleLibrary())
        return (sheet, ExportPlan(sheet: sheet))
    }

    func testPlanGroups() throws {
        let (_, plan) = try plan()
        XCTAssertEqual(plan.name, "2027-03-14 Sarah wedding")
        XCTAssertEqual(plan.groups.map(\.name), ["01 Grand entrance", "02 First dance", "Must play", "Play if possible"])
        XCTAssertEqual(plan.all.count, 6)
        XCTAssertEqual(plan.all.first?.title, "Crazy In Love (Clean)")
        XCTAssertEqual(ExportPlan.safeName("a/b: c%%d\n"), "a b c d")
    }

    func testM3U() throws {
        let text = M3UWriter.render(try plan().1.all)
        XCTAssertTrue(text.hasPrefix("#EXTM3U\n#EXTINF:200,Beyonce - Crazy In Love (Clean)\n/Users/dj/Music/Beyonce - Crazy In Love (Clean).mp3\n"))
    }

    func testCSVNeutralizesFormulas() throws {
        var (sheet, _) = try plan()
        sheet.entries[0].song?.notes = "=HYPERLINK(\"x\")"
        let csv = CSVPrepSheetWriter.render(sheet)
        XCTAssertTrue(csv.contains("\"'=HYPERLINK(\"\"x\"\")\""))
        XCTAssertTrue(csv.contains("Do not play,,,Cha Cha Slide,DJ Casper,,In library: keep out,,"))
        XCTAssertTrue(csv.contains("Get this song"))
        XCTAssertTrue(csv.contains("No song picked yet"))
    }

    func testRekordboxXMLIsValidAndEscaped() throws {
        var (_, plan) = try plan()
        plan.all[0].title = "Rock & Roll <\"Live\">"
        plan.all[0].path = "/Users/dj/Music/Rock & Roll #1.mp3"
        let xml = RekordboxXMLWriter.render(plan)
        XCTAssertTrue(xml.contains("Name=\"Rock &amp; Roll &lt;&quot;Live&quot;&gt;\""))
        XCTAssertTrue(xml.contains("Location=\"file://localhost/Users/dj/Music/Rock%20%26%20Roll%20%231.mp3\""))
        let parser = XMLParser(data: Data(xml.utf8))
        XCTAssertTrue(parser.parse(), "\(String(describing: parser.parserError))")
        XCTAssertTrue(xml.contains("<NODE Name=\"00 Whole set\" Type=\"1\" KeyType=\"0\" Entries=\"6\">"))
    }

    func testSeratoLocationsAndBytes() throws {
        XCTAssertEqual(SeratoCrateWriter.location(of: "/Volumes/Gigs/Pop/a.mp3", homeSeratoFolder: "/Users/dj/Music/_Serato_").seratoFolder, "/Volumes/Gigs/_Serato_")
        XCTAssertEqual(SeratoCrateWriter.location(of: "/Volumes/Gigs/Pop/a.mp3", homeSeratoFolder: "/H").storedPath, "Pop/a.mp3")
        XCTAssertEqual(SeratoCrateWriter.location(of: "/Users/dj/Music/a.mp3", homeSeratoFolder: "/H").storedPath, "Users/dj/Music/a.mp3")
        let bytes = SeratoCrateWriter.crateBytes(storedPaths: ["Pop/a.mp3", "Pop/b é.mp3"])
        XCTAssertEqual(try SeratoCrateWriter.storedPaths(inCrate: bytes), ["Pop/a.mp3", "Pop/b é.mp3"])
        let records = try SeratoTLV.parse(bytes)
        XCTAssertEqual(records.first?.tag, "vrsn")
        XCTAssertEqual(SeratoTLV.decodeText(records[0].payload), "1.0/Serato ScratchLive Crate")
        XCTAssertEqual(records.filter { $0.tag == "otrk" }.count, 2)
    }

    func testSeratoFilesSplitByDrive() throws {
        let (_, plan) = try plan()
        let files = SeratoCrateWriter.files(for: plan, homeSeratoFolder: "/Users/dj/Music/_Serato_")
        let names = files.map { ($0.path as NSString).lastPathComponent }
        XCTAssertTrue(names.allSatisfy { $0.hasPrefix("Booth Buddy%%2027-03-14 Sarah wedding") })
        XCTAssertTrue(files.contains { $0.path.hasPrefix("/Volumes/Gigs/_Serato_/Subcrates/") })
        XCTAssertTrue(files.contains { $0.path == "/Users/dj/Music/_Serato_/Subcrates/Booth Buddy%%2027-03-14 Sarah wedding%%02 First dance.crate" })
        XCTAssertEqual(files.filter { $0.path.hasSuffix("Sarah wedding.crate") }.map(\.trackCount).reduce(0, +), 6)
    }

    func testSeratoWriteIsGatedAndOnlyTouchesItsOwnCrates() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("bb-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: home) }
        let serato = home + "/_Serato_"
        try fm.createDirectory(atPath: serato + "/Subcrates", withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: URL(fileURLWithPath: serato + "/Subcrates/My Crate.crate"))
        try Data("keep".utf8).write(to: URL(fileURLWithPath: serato + "/database V2"))
        try Data("stale".utf8).write(to: URL(fileURLWithPath: serato + "/Subcrates/Booth Buddy%%2027-03-14 Sarah wedding%%09 Old moment.crate"))

        var event = try Fixture.events().events[0]
        let lib = LibraryIndex(sampleLibrary().tracks.map { var t = $0; t.path = home + "/" + t.fileName; return t })
        let plan = ExportPlan(sheet: PrepBuilder.build(event, library: lib))

        event.plannerStatus = .submitted
        XCTAssertThrowsError(try SeratoCrateWriter.write(plan, event: event, homeSeratoFolder: serato)) {
            XCTAssertEqual($0 as? SeratoCrateWriter.WriteError, .planNotConfirmed)
        }
        event.plannerStatus = .confirmed
        // Tracks under the temp folder are not on /Volumes, so they all go to the home library.
        let written = try SeratoCrateWriter.write(plan, event: event, homeSeratoFolder: serato)
        XCTAssertEqual(written.count, plan.groups.count + 1)
        let names = try fm.contentsOfDirectory(atPath: serato + "/Subcrates").sorted()
        XCTAssertTrue(names.contains("My Crate.crate"))
        XCTAssertFalse(names.contains("Booth Buddy%%2027-03-14 Sarah wedding%%09 Old moment.crate"))
        XCTAssertEqual(try String(contentsOfFile: serato + "/database V2", encoding: .utf8), "keep")
        let whole = try XCTUnwrap(fm.contents(atPath: serato + "/Subcrates/Booth Buddy%%2027-03-14 Sarah wedding.crate"))
        XCTAssertEqual(try SeratoCrateWriter.storedPaths(inCrate: [UInt8](whole)).count, 6)
        // Writing again replaces cleanly.
        XCTAssertNoThrow(try SeratoCrateWriter.write(plan, event: event, homeSeratoFolder: serato))
    }

    func testSeratoWriteNeedsSeratoFolder() throws {
        var event = try Fixture.events().events[0]
        event.plannerStatus = .locked
        let plan = ExportPlan(sheet: PrepBuilder.build(event, library: sampleLibrary()))
        XCTAssertThrowsError(try SeratoCrateWriter.write(plan, event: event, homeSeratoFolder: "/nonexistent-\(UUID().uuidString)/_Serato_"))
    }
}
