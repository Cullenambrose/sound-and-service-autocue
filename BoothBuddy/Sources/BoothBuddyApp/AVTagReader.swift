#if os(macOS)
import AVFoundation
import Foundation
import LibraryImport

/// Reads title, artist, album, genre and length with AVFoundation (read only).
struct AVTagReader: TrackTagReader {
    func tags(forFileAt path: String) async -> (title: String?, artist: String?, album: String?, genre: String?, durationSeconds: Double?) {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        var title: String?, artist: String?, album: String?, genre: String?, duration: Double?
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey, let value = try? await item.load(.stringValue) else { continue }
                switch key {
                case .commonKeyTitle: title = value
                case .commonKeyArtist: artist = value
                case .commonKeyAlbumName: album = value
                case .commonKeyType: genre = value
                default: break
                }
            }
        }
        if let time = try? await asset.load(.duration), time.isNumeric { duration = time.seconds }
        return (title, artist, album, genre, duration)
    }
}
#endif
