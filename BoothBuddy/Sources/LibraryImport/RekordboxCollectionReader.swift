import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import PrepCore

/// Reads the COLLECTION of a rekordbox XML export ("File > Export Collection in xml format")
/// or a Music app library export. Read only.
public enum RekordboxCollectionReader {
    public enum ReadError: Error, Equatable { case notRekordboxXML, malformed(String) }

    public static func read(_ data: Data) throws -> [LibraryTrack] {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw ReadError.malformed(parser.parserError.map { "\($0)" } ?? "unknown") }
        guard delegate.sawRoot else { throw ReadError.notRekordboxXML }
        return delegate.tracks
    }

    /// `file://localhost/Users/me/A%20B.mp3` -> `/Users/me/A B.mp3`
    public static func path(fromLocation location: String) -> String? {
        var s = location
        for prefix in ["file://localhost", "file://"] where s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)); break }
        guard s.hasPrefix("/") else { return nil }
        return s.removingPercentEncoding ?? s
    }

    final class Delegate: NSObject, XMLParserDelegate {
        var tracks: [LibraryTrack] = []
        var sawRoot = false
        var inCollection = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            switch name {
            case "DJ_PLAYLISTS": sawRoot = true
            case "COLLECTION": inCollection = true
            case "TRACK" where inCollection:
                guard let location = attributes["Location"], let path = RekordboxCollectionReader.path(fromLocation: location) else { return }
                let fallback = FilenameTrackParser.parse(fileName: (path as NSString).lastPathComponent)
                let title = attributes["Name"].flatMap { $0.isEmpty ? nil : $0 } ?? fallback.title
                tracks.append(LibraryTrack(
                    path: path, title: title, artist: attributes["Artist"].flatMap { $0.isEmpty ? nil : $0 } ?? fallback.artist ?? "",
                    album: attributes["Album"], genre: attributes["Genre"],
                    bpm: attributes["AverageBpm"].flatMap(Double.init), key: attributes["Tonality"],
                    durationSeconds: attributes["TotalTime"].flatMap(Double.init), comment: attributes["Comments"],
                    source: .rekordbox))
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "COLLECTION" { inCollection = false }
        }
    }
}
