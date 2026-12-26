import Foundation

// Keep this Foundation section in sync with desktop/StudioApp.swift.
struct HarmonizeSettings: Equatable {
    var balance = 0.5
    var mode = "safe"
    var direction = "any"
    var maxJump: Double?
    var aiMiniSets = false

    func merging(into policy: [String: Any]) -> [String: Any] {
        var result = policy
        if balance != 0.5 { result["bpm_key_balance"] = balance }
        if mode != "safe" { result["harmonic_mode"] = mode }
        if direction != "any" { result["tempo_direction"] = direction }
        if let maxJump { result["max_bpm_jump"] = maxJump }
        return result
    }
}

struct MiniSetGroup: Codable, Equatable {
    let label: String
    let summary: String
    let trackIds: [String]
    let handoffToNext: String?
}

struct MiniSetMetadata: Codable, Equatable {
    let enabled: Bool
    let cacheHit: Bool
    let usedFallback: Bool
    let status: String
    let note: String
    let model: String?
    let groups: [MiniSetGroup]

    var statusText: String {
        if usedFallback {
            return "AI mini-sets unavailable — showing harmonized order" + (note.isEmpty ? "" : " · " + note)
        }
        return cacheHit ? "AI mini-sets · cached" : "AI mini-sets · grouped by vibe"
    }

    func headers(for ids: [String]) -> [String: MiniSetGroup] {
        guard !usedFallback else { return [:] }
        var result: [String: MiniSetGroup] = [:]
        for group in groups {
            let members = Set(group.trackIds)
            if let first = ids.first(where: members.contains) { result[first] = group }
        }
        return result
    }
}

struct TransitionBadge: Codable, Equatable {
    enum Tier: String, Codable { case green, yellow, blue, clash }
    let fromId: String
    let toId: String
    let tier: Tier
    let camelotMove: String
    let bpmDelta: Double?
    let reason: String
}

struct HarmonizedTrack: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let path: String?
    let durationS: Double?
}

struct BridgeCandidate: Codable, Equatable {
    let fileId: String
    let track: HarmonizedTrack
    let score: Double
    let transitions: [TransitionBadge]
}

struct BridgeResponse: Codable, Equatable {
    let bridges: [BridgeCandidate]
}

struct HarmonizedOrder: Equatable {
    var tracks: [HarmonizedTrack]
    var transitions: [TransitionBadge]

    static func nextIndex(after index: Int, count: Int) -> Int {
        count > 1 ? (index + 1) % min(count, 3) : 0
    }

    // Older plans can lack badges. Identify edges by file ID even in a sparse list.
    func inserting(_ bridge: BridgeCandidate, after index: Int) -> Self? {
        guard tracks.indices.contains(index), tracks.indices.contains(index + 1),
              bridge.fileId == bridge.track.id, !tracks.contains(where: { $0.id == bridge.fileId }),
              bridge.transitions.count == 2 else { return nil }
        let a = tracks[index].id, b = tracks[index + 1].id
        let first = bridge.transitions[0], second = bridge.transitions[1]
        guard first.fromId == a, first.toId == bridge.fileId,
              second.fromId == bridge.fileId, second.toId == b else { return nil }
        var result = self
        result.tracks.insert(bridge.track, at: index + 1)
        let edges = transitions + bridge.transitions
        result.transitions = zip(result.tracks, result.tracks.dropFirst()).compactMap { left, right in
            edges.first { $0.fromId == left.id && $0.toId == right.id }
        }
        return result
    }
}

// Only the optional grouping envelope is needed by the Foundation client.
struct NativePlanResponse: Decodable {
    let miniSets: MiniSetMetadata?
}
