import XCTest
@testable import PrepCore

final class SetlistHarmonizerTests: XCTestCase {
    func testDefaultsAndAdvancedPrecedence() throws {
        XCTAssertTrue(HarmonizeSettings().merging(into: [:]).isEmpty)
        let advanced: [String: AnyHashable] = ["target_minutes": 9, "max_bpm_jump": 4,
                                       "harmonic_mode": "safe", "tempo_direction": "descending"]
        let defaults = HarmonizeSettings().merging(into: advanced)
        XCTAssertEqual(try XCTUnwrap(defaults as? [String: AnyHashable]), advanced)
        let settings = HarmonizeSettings(balance: 0, mode: "bold", direction: "phase_arc", maxJump: 3)
        let merged = settings.merging(into: advanced)
        XCTAssertEqual(Set(merged.keys), Set(advanced.keys).union(["bpm_key_balance"]))
        XCTAssertEqual(merged["target_minutes"] as? Int, 9)
        XCTAssertEqual(merged["bpm_key_balance"] as? Double, 0)
        XCTAssertEqual(merged["harmonic_mode"] as? String, "bold")
        XCTAssertEqual(merged["tempo_direction"] as? String, "phase_arc")
        XCTAssertEqual(merged["max_bpm_jump"] as? Double, 3)
    }

    func testBridgeResponseAndInsertion() throws {
        let data = Data("""
        {"bridges":[{"file_id":"x","track":{"id":"x","title":"New","artist":"DJ"},"score":9.5,
          "transitions":[
            {"from_id":"a","to_id":"x","tier":"blue","camelot_move":"diagonal","bpm_delta":-2,"reason":"Lift"},
            {"from_id":"x","to_id":"b","tier":"yellow","camelot_move":"+1","bpm_delta":null,"reason":"Unknown BPM"}
          ]}]}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let bridge = try XCTUnwrap(decoder.decode(BridgeResponse.self, from: data).bridges.first)
        XCTAssertEqual(bridge.transitions.first?.tier, .blue)
        XCTAssertEqual(bridge.transitions.first?.bpmDelta, -2)
        XCTAssertEqual(bridge.transitions.first?.camelotMove, "diagonal")
        XCTAssertNil(bridge.transitions.last?.bpmDelta)
        let tracks = ["p", "a", "b", "q"].map {
            HarmonizedTrack(id: $0, title: $0, artist: "DJ", path: nil, durationS: 180)
        }
        let badges = zip(tracks, tracks.dropFirst()).map {
            TransitionBadge(fromId: $0.id, toId: $1.id, tier: $0.id == "a" ? .clash : .green,
                            camelotMove: "same", bpmDelta: 1, reason: "Test")
        }
        let original = HarmonizedOrder(tracks: tracks, transitions: badges)
        let edited = try XCTUnwrap(original.inserting(bridge, after: 1))
        XCTAssertEqual(edited.tracks.map(\.id), ["p", "a", "x", "b", "q"])
        XCTAssertEqual(edited.transitions, [badges[0]] + bridge.transitions + [badges[2]])
        XCTAssertNil(original.inserting(bridge, after: 0))
        XCTAssertNil(original.inserting(bridge, after: 3))
        XCTAssertNil(edited.inserting(bridge, after: 1))
        let legacy = HarmonizedOrder(tracks: tracks, transitions: [])
        XCTAssertEqual(legacy.inserting(bridge, after: 1)?.transitions, bridge.transitions)
    }

    func testCycle() {
        for count in 0...1 { XCTAssertEqual(HarmonizedOrder.nextIndex(after: 0, count: count), 0) }
        XCTAssertEqual(HarmonizedOrder.nextIndex(after: 1, count: 2), 0)
        XCTAssertEqual((0...2).map { HarmonizedOrder.nextIndex(after: $0, count: 3) }, [1, 2, 0])
    }
}

extension SetlistHarmonizerTests {
    func testMiniSetResponseAndEditedHeaders() throws {
        XCTAssertFalse(HarmonizeSettings().aiMiniSets)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        XCTAssertNil(try decoder.decode(NativePlanResponse.self, from: Data("{}".utf8)).miniSets)
        let data = Data("""
        {"mini_sets":{"enabled":true,"cache_hit":true,"used_fallback":false,
          "status":"cached","note":"Grouped","model":"fixture","groups":[
          {"label":"Disco","summary":"Warm up","track_ids":["a","b"],"handoff_to_next":"echo_out"},
          {"label":"House","summary":"Build","track_ids":["c"],"handoff_to_next":null}]}}
        """.utf8)
        let meta = try XCTUnwrap(decoder.decode(NativePlanResponse.self, from: data).miniSets)
        XCTAssertEqual(meta.statusText, "AI mini-sets · cached")
        let headers = meta.headers(for: ["c", "bridge", "b", "a"])
        XCTAssertEqual(headers.count, 2)
        XCTAssertEqual(headers["b"]?.label, "Disco")
        XCTAssertEqual(headers["b"]?.handoffToNext, "echo_out")
        XCTAssertEqual(headers["c"]?.summary, "Build")
    }

    func testMiniSetFallback() {
        let meta = MiniSetMetadata(enabled: true, cacheHit: false, usedFallback: true,
                                   status: "fallback_offline", note: "Offline", model: nil, groups: [])
        XCTAssertEqual(meta.statusText, "AI mini-sets unavailable — showing harmonized order · Offline")
        XCTAssertTrue(meta.headers(for: ["a"]).isEmpty)
    }
}
