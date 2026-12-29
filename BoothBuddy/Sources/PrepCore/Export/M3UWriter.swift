import Foundation

/// Extended M3U (UTF-8). djay, VirtualDJ, Engine DJ, Traktor and rekordbox all import it.
public enum M3UWriter {
    public static func render(_ tracks: [LibraryTrack]) -> String {
        var lines = ["#EXTM3U"]
        for track in tracks {
            let seconds = track.durationSeconds.map { Int($0.rounded()) } ?? -1
            let label = track.displayName.components(separatedBy: .newlines).joined(separator: " ")
            lines.append("#EXTINF:\(seconds),\(label)")
            lines.append(track.path)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
