import Foundation

/// rekordbox "Import playlist" XML (DJ_PLAYLISTS 1.0.0): one folder "Booth Buddy" >
/// booking folder > playlists for the whole set and each group.
public enum RekordboxXMLWriter {
    public static func render(_ plan: ExportPlan) -> String {
        var ids: [String: Int] = [:]
        var collection: [LibraryTrack] = []
        for track in plan.all + plan.groups.flatMap(\.tracks) where ids[track.path] == nil {
            ids[track.path] = collection.count + 1
            collection.append(track)
        }
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        xml += "<DJ_PLAYLISTS Version=\"1.0.0\">\n"
        xml += "  <PRODUCT Name=\"Booth Buddy\" Version=\"1.0\" Company=\"\"/>\n"
        xml += "  <COLLECTION Entries=\"\(collection.count)\">\n"
        for track in collection {
            var attrs = [
                ("TrackID", String(ids[track.path]!)),
                ("Name", track.title),
                ("Artist", track.artist),
            ]
            if let album = track.album { attrs.append(("Album", album)) }
            if let genre = track.genre { attrs.append(("Genre", genre)) }
            if let bpm = track.bpm { attrs.append(("AverageBpm", String(format: "%.2f", bpm))) }
            if let key = track.key { attrs.append(("Tonality", key)) }
            if let seconds = track.durationSeconds { attrs.append(("TotalTime", String(Int(seconds.rounded())))) }
            attrs.append(("Location", fileURL(track.path)))
            xml += "    <TRACK " + attrs.map { "\($0.0)=\"\(escape($0.1))\"" }.joined(separator: " ") + "/>\n"
        }
        xml += "  </COLLECTION>\n"
        xml += "  <PLAYLISTS>\n"
        xml += "    <NODE Type=\"0\" Name=\"ROOT\" Count=\"1\">\n"
        xml += "      <NODE Type=\"0\" Name=\"\(escape(ExportPlan.rootName))\" Count=\"1\">\n"
        xml += "        <NODE Type=\"0\" Name=\"\(escape(plan.name))\" Count=\"\(plan.groups.count + 1)\">\n"
        func playlist(_ name: String, _ tracks: [LibraryTrack]) -> String {
            var s = "          <NODE Name=\"\(escape(name))\" Type=\"1\" KeyType=\"0\" Entries=\"\(tracks.count)\">\n"
            for t in tracks { s += "            <TRACK Key=\"\(ids[t.path]!)\"/>\n" }
            return s + "          </NODE>\n"
        }
        xml += playlist("00 Whole set", plan.all)
        for group in plan.groups { xml += playlist(group.name, group.tracks) }
        xml += "        </NODE>\n      </NODE>\n    </NODE>\n  </PLAYLISTS>\n</DJ_PLAYLISTS>\n"
        return xml
    }

    /// `file://localhost/Users/me/Music/A%20B.mp3`, the form rekordbox writes.
    public static func fileURL(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "&;?#%+")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        return "file://localhost" + (encoded.hasPrefix("/") ? encoded : "/" + encoded)
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            case "\n": out += "&#10;"
            case "\t": out += "&#9;"
            default:
                if scalar.value < 0x20 { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}
