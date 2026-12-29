#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Where Booth Buddy looks for songs. Everything here only reads files.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your music library").font(.title2.weight(.semibold))
                CobaltStatusBadge(title: model.librarySummary, symbol: "music.note.list",
                                  color: model.library.count > 0 ? CobaltTheme.ready : CobaltTheme.info)
                Text("Booth Buddy only reads your library. It never moves, renames or retags files.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 9) {
                Label("djay Pro / Master Music", systemImage: "music.note.house").font(.headline)
                Text(model.masterMusic.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button("Use Master Music") {
                        Task { await model.loadDjay(folder: model.masterMusic) }
                    }.buttonStyle(CobaltPrimaryButtonStyle())
                    Button("Choose folder…") {
                        if let url = pick(file: false, djay: true) { Task { await model.loadDjay(folder: url) } }
                    }
                    Button("Import CSV, M3U8 or XML…") {
                        if let url = pick(file: true, djay: true) {
                            Task { await model.loadDjay(folder: model.masterMusic, playlist: url) }
                        }
                    }
                }
                if let result = model.djayVerification {
                    Text("Checked against Master Music · \(result.source)").font(.caption).lineLimit(1)
                    DjayBadges(matched: result.matched, missing: result.missing)
                } else {
                    Text("Scan or import to verify local paths.").font(.caption).foregroundStyle(.secondary)
                }
                if let error = model.errorMessage { Text(error).font(.caption).foregroundStyle(CobaltTheme.error) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(CobaltCard())
            .disabled(model.isLoadingLibrary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                sourceButton("Serato", detail: seratoDetail, symbol: "opticaldisc") {
                    Task { await model.loadSerato() }
                }
                .disabled(model.seratoDatabases.isEmpty)
                sourceButton("rekordbox", detail: "Import a collection XML", symbol: "doc.text") {
                    if let url = pick(file: true) { Task { await model.importRekordbox(url) } }
                }
                sourceButton("A folder", detail: "Scan a music folder", symbol: "folder") {
                    if let url = pick(file: false) { Task { await model.scanFolder(url) } }
                }
            }
            .disabled(model.isLoadingLibrary)

            HStack {
                if model.isLoadingLibrary { ProgressView().controlSize(.small); Text("Reading your library...") }
                Spacer()
                if model.library.count > 0 && !model.isLoadingLibrary {
                    Button("Clear") { model.clearLibrary() }.buttonStyle(CobaltSecondaryButtonStyle()).help("Forget the songs Booth Buddy has read. Your files are not touched.")
                }
                Button("Done") { dismiss() }.buttonStyle(CobaltPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 620)
        .background(CobaltTheme.canvas)
        .tint(CobaltTheme.cobalt)
    }

    private var seratoDetail: String {
        let count = model.seratoDatabases.count
        switch count {
        case 0: return "Not found on this Mac"
        case 1: return "Read your Serato library"
        default: return "Read \(count) Serato libraries"
        }
    }

    private func sourceButton(_ title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title).foregroundStyle(CobaltTheme.info)
                    .padding(10).background(CobaltTheme.tintSurface, in: Circle()).accessibilityHidden(true)
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 110)
            .modifier(CobaltCard(padding: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func pick(file: Bool, djay: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = file
        panel.canChooseDirectories = !file
        panel.allowsMultipleSelection = false
        if djay {
            if file {
                panel.allowedContentTypes = ["csv", "m3u", "m3u8", "xml"].compactMap { UTType(filenameExtension: $0) }
            } else { panel.directoryURL = model.masterMusic }
            panel.message = file ? "Choose a djay Pro playlist export." : "Choose your Master Music folder."
            return panel.runModal() == .OK ? panel.url : nil
        }
        if file { panel.allowedContentTypes = [.xml] }
        panel.message = file ? "Choose the XML file you exported from rekordbox (File > Export Collection in xml format)."
                             : "Choose a folder with your music."
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct DjayBadges: View {
    let matched: Int
    let missing: Int

    var body: some View {
        HStack {
            CobaltStatusBadge(title: "\(matched) matched locally", symbol: "checkmark.circle", color: CobaltTheme.ready)
            CobaltStatusBadge(title: "\(missing) missing", symbol: "exclamationmark.triangle", color: CobaltTheme.warning)
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("Booking account") {
                LabeledContent("Site", value: model.siteAddress.isEmpty ? "Not set" : model.siteAddress)
                if case let .connected(name) = model.connection {
                    LabeledContent("Business", value: name)
                    Button("Disconnect This Mac", role: .destructive) { model.disconnect() }
                } else {
                    Text("Not connected").foregroundStyle(.secondary)
                }
            }
            Section("Library") {
                Text(model.librarySummary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .padding()
        .background(CobaltTheme.canvas)
    }
}
#endif
