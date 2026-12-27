#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PrepCore

/// One gig: the client's picks, what was found, and export options.
struct PrepView: View {
    @Environment(AppModel.self) private var model
    let sheet: PrepSheet
    @State private var busy = false

    private var event: BookingEvent { sheet.event }

    var body: some View {
        List {
            Section {
                header.modifier(CobaltCard())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(PrepSheet.Section.allCases, id: \.self) { section in
                let entries = sheet.entries(in: section)
                if !entries.isEmpty {
                    Section(section.title) {
                        ForEach(entries) { entry in
                            EntryRow(entry: entry, bookingID: event.bookingId, library: model.library)
                                .listRowBackground(CobaltTheme.card)
                        }
                    }
                }
            }
            if sheet.event.music.isEmpty {
                Section {
                    Text("The client hasn't added any music yet.").foregroundStyle(.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CobaltTheme.canvas)
        .navigationTitle(event.displayTitle)
    }

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.displayTitle).font(.title2.weight(.semibold))
                    Text(Formatting.date(event.eventDate, start: event.startTime)).foregroundStyle(.secondary)
                }
                Spacer()
                StatusChip(status: event.plannerStatus)
            }

            readinessLine

            if let change = event.planChangeSummary {
                Label(change, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.medium))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(CobaltTheme.warning.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel(change)
            } else if let last = event.lastPrep {
                Label("Last prep: \(last.summary).", systemImage: "checkmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if !event.canWriteCrates {
                Label("The client is still planning. You can preview and save playlist files now. Serato crates are written once the client confirms the plan.",
                      systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if let prefs = event.preferences { PreferencesSummary(preferences: prefs) }

            HStack(spacing: 10) {
                Button {
                    run { await model.exportToSerato(event.bookingId) }
                } label: {
                    Label("Send to Serato", systemImage: "square.stack.3d.down.right")
                }
                .buttonStyle(CobaltPrimaryButtonStyle()).controlSize(.large)
                .disabled(!event.canWriteCrates || sheet.exportOrder.isEmpty || busy)
                .help("Writes crates under Booth Buddy in Serato. Your other crates and your library are not changed.")

                Button(ExportTarget.djayPro.label) { run { await model.saveFile(.djayPro, bookingID: event.bookingId) } }
                    .buttonStyle(CobaltSecondaryButtonStyle())
                    .disabled(sheet.exportOrder.isEmpty || busy || model.isLoadingLibrary)
                    .help("Save M3U8 and XML using verified Master Music paths.")

                Menu {
                    Button(ExportTarget.rekordbox.label) { run { await model.saveFile(.rekordbox, bookingID: event.bookingId) } }
                    Button(ExportTarget.m3u.label) { run { await model.saveFile(.m3u, bookingID: event.bookingId) } }
                    Divider()
                    Button(ExportTarget.csv.label) { run { await model.saveFile(.csv, bookingID: event.bookingId) } }
                } label: {
                    Label("Save a File", systemImage: "square.and.arrow.down")
                }
                .menuStyle(.button).buttonStyle(CobaltSecondaryButtonStyle()).fixedSize()
                .disabled(busy)

                if busy { ProgressView().controlSize(.small) }
            }
            if let report = model.djayExports[event.bookingId] {
                Text("djay Pro · \(report.files.isEmpty ? "Nothing saved" : "M3U8 + XML") · \(model.masterMusic.path)")
                    .font(.caption).foregroundStyle(.secondary)
                DjayBadges(matched: report.matchedCount, missing: report.missingCount + sheet.missing.count)
            }
        }
    }

    @ViewBuilder private var readinessLine: some View {
        let r = sheet.readiness
        let missing = sheet.missing.count
        let noSong = sheet.momentsWithoutSong.count
        let hits = sheet.doNotPlayHits.count
        VStack(alignment: .leading, spacing: 6) {
            if r.total > 0 {
                ProgressView(value: Double(r.found), total: Double(r.total)) {
                    Text("\(r.found) of \(r.total) songs found in your library")
                }
                .tint(CobaltTheme.cobalt)
                .accessibilityValue("\(r.found) of \(r.total)")
            }
            if missing > 0 { Text(missing == 1 ? "1 song to get before the gig." : "\(missing) songs to get before the gig.").font(.callout) }
            if noSong > 0 { Text(noSong == 1 ? "1 moment has no song picked yet." : "\(noSong) moments have no song picked yet.").font(.callout).foregroundStyle(.secondary) }
            if hits > 0 { Text(hits == 1 ? "1 do-not-play song is in your library. Booth Buddy keeps it out of the crates." : "\(hits) do-not-play songs are in your library. Booth Buddy keeps them out of the crates.").font(.callout).foregroundStyle(.secondary) }
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}

struct PreferencesSummary: View {
    let preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if preferences.cleanEditsOnly {
                Label("Clean edits only", systemImage: "checkmark.shield").font(.callout)
            }
            Label(policyText, systemImage: "person.2").font(.callout).foregroundStyle(.secondary)
            let lots = preferences.genres.filter { $0.value == .lots }.keys.sorted()
            let never = preferences.genres.filter { $0.value == .never }.keys.sorted()
            if !lots.isEmpty { Text("More of: \(lots.joined(separator: ", "))").font(.callout).foregroundStyle(.secondary) }
            if !never.isEmpty { Text("Avoid: \(never.joined(separator: ", "))").font(.callout).foregroundStyle(.secondary) }
            ForEach(preferences.playlistLinks, id: \.url) { link in
                // Client-provided links open in the browser only when they are https.
                if let url = URL(string: link.url), url.scheme == "https" {
                    Link(link.label ?? "Client playlist", destination: url).font(.callout)
                }
            }
            if let notes = preferences.notes, !notes.isEmpty {
                Text(notes).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var policyText: String {
        switch preferences.guestRequestPolicy {
        case .djDiscretion: return "Guest requests: your call"
        case .onlyFromList: return "Guest requests: only songs from their lists"
        case .noRequests: return "Guest requests: none"
        }
    }
}

struct EntryRow: View {
    @Environment(AppModel.self) private var model
    let entry: PrepSheet.Entry
    let bookingID: String
    let library: LibraryIndex

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let moment = entry.moment {
                    Text([moment.time, moment.title].compactMap { $0 }.joined(separator: "  "))
                        .font(.caption.weight(.semibold)).foregroundStyle(CobaltTheme.actionText)
                }
                if let song = entry.song {
                    Text(song.title).font(.body.weight(.medium))
                    if !song.artist.isEmpty { Text(song.artist).foregroundStyle(.secondary) }
                } else {
                    Text("No song picked yet").foregroundStyle(.secondary)
                }
                detail
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                CobaltStatusBadge(title: symbol.label, symbol: symbol.name, color: symbol.color)
                    .accessibilityLabel(symbol.label)
                if entry.section != .doNotPlay, entry.song != nil { chooser }
            }
        }
        .padding(.vertical, 7)
    }

    @ViewBuilder private var detail: some View {
        let edit = entry.song?.version ?? entry.moment?.cue?.version
        if let edit, !edit.isEmpty { Text("Edit wanted: \(edit)").font(.caption).foregroundStyle(.secondary) }
        if let cue = entry.moment?.cue, let fade = cue.fade {
            Text(cueText(fade, cue.seconds)).font(.caption).foregroundStyle(.secondary)
        }
        switch entry.outcome {
        case let .found(choice, alternatives, warnings):
            if entry.section == .doNotPlay {
                Text(alternatives.isEmpty ? "In your library: \(choice.fileName). Kept out of the crates."
                                          : "\(alternatives.count + 1) files in your library. Kept out of the crates.")
                    .font(.caption).foregroundStyle(CobaltTheme.warningText)
            } else {
                Text(choice.fileName).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                ForEach(warnings, id: \.self) { warning in
                    Text(warning.message).font(.caption).foregroundStyle(CobaltTheme.warningText)
                }
            }
        case .maybe(let candidates):
            Text(candidates.count == 1 ? "A close match is in your library. Check it and pick it if it's right."
                                       : "\(candidates.count) close matches are in your library. Pick the right one.")
                .font(.caption).foregroundStyle(CobaltTheme.warningText)
        case .missing:
            if entry.section == .doNotPlay {
                Text("Not in your library.").font(.caption).foregroundStyle(.secondary)
            } else if entry.song != nil {
                Text("Not in your library yet.").font(.caption).foregroundStyle(CobaltTheme.error)
            }
        }
        if entry.conflictsWithDoNotPlay {
            Text("This song is also on the do-not-play list. Booth Buddy leaves it out until you check with the client.")
                .font(.caption).foregroundStyle(CobaltTheme.error)
        }
        if let notes = entry.song?.notes ?? entry.moment?.notes, !notes.isEmpty {
            Text(notes).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var chooser: some View {
        Menu {
            let options = choices
            if !options.isEmpty {
                ForEach(options, id: \.path) { track in
                    Button(track.fileName) { model.choose(track, entryID: entry.id, bookingID: bookingID) }
                }
                Divider()
            }
            Button("Choose a File...") { pickFile() }
            if let chosen = entry.chosenTrack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: chosen.path)]) }
            }
        } label: {
            Text(entry.outcome.isFound ? "Change" : "Pick")
        }
        .menuStyle(.button).buttonStyle(CobaltSecondaryButtonStyle()).fixedSize()
        .accessibilityLabel(entry.outcome.isFound ? "Change file" : "Pick a file")
    }

    private var choices: [LibraryTrack] {
        switch entry.outcome {
        case let .found(_, alternatives, _): return alternatives
        case let .maybe(candidates): return candidates
        case .missing: return []
        }
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        panel.message = "Pick the file to play for \(entry.song?.title ?? "this moment")."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let parsed = LibraryTrack(path: url.path, title: entry.song?.title ?? url.deletingPathExtension().lastPathComponent,
                                  artist: entry.song?.artist ?? "", source: .folder)
        model.choose(parsed, entryID: entry.id, bookingID: bookingID)
    }

    private func cueText(_ fade: SongCue.Fade, _ seconds: Double?) -> String {
        let at = seconds.map { s -> String in
            let t = Int(s.rounded()); return String(format: " at %d:%02d", t / 60, t % 60)
        } ?? ""
        switch fade {
        case .full: return "Play it all the way through"
        case .fade: return "Fade out\(at)"
        case .cut: return "Cut\(at)"
        }
    }

    private var symbol: (name: String, color: Color, label: String) {
        if entry.section == .doNotPlay {
            return entry.outcome.isFound ? ("nosign", CobaltTheme.warning, "Do not play, in your library") : ("nosign", CobaltTheme.info, "Do not play")
        }
        if entry.conflictsWithDoNotPlay { return ("exclamationmark.triangle.fill", CobaltTheme.error, "Conflicts with do not play") }
        switch entry.outcome {
        case .found(_, _, let warnings):
            return warnings.isEmpty ? ("checkmark.circle.fill", CobaltTheme.ready, "Found") : ("checkmark.circle", CobaltTheme.warning, "Found, check it")
        case .maybe: return ("questionmark.circle.fill", CobaltTheme.warning, "Close match")
        case .missing: return entry.song == nil ? ("circle.dashed", CobaltTheme.info, "No song yet") : ("xmark.circle.fill", CobaltTheme.error, "Missing")
        }
    }
}
#endif
