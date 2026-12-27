#if os(macOS)
import AppKit
import Foundation
import Observation
import LibraryImport
import PrepCore
import PrepSync

/// Everything the window shows. All work that touches files or the network runs off the
/// main thread; results come back here.
@MainActor
@Observable
final class AppModel {
    enum Connection: Equatable {
        case notConnected
        case pairing(PairingTicket)
        case connected(String)   // business name
    }

    // Connection
    var siteAddress: String = UserDefaults.standard.string(forKey: "siteAddress") ?? ""
    var connection: Connection = .notConnected
    var isConnected: Bool { if case .connected = connection { return true } else { return false } }

    // Gigs
    var events: [BookingEvent] = []
    var selectedBookingID: String?
    var lastRefreshed: Date?
    var isRefreshing = false

    // Library
    var library = LibraryIndex([])
    var librarySummary: String = "No library loaded yet"
    var masterMusic = UserDefaults.standard.url(forKey: "masterMusic") ?? DjayProLibraryReader.defaultFolder
    var djayVerification: (matched: Int, missing: Int, source: String)?
    var djayExports: [String: DjayProExporter.Report] = [:]
    var isLoadingLibrary = false

    // Prep lists, kept so the DJ's file choices survive a refresh.
    private(set) var sheets: [String: PrepSheet] = [:]
    @ObservationIgnored private var choices: [String: [String: String]] = [:]   // booking -> entry id -> path

    // Messages
    var notice: String?
    var errorMessage: String?

    @ObservationIgnored private var pairingTask: Task<Void, Never>?

    // MARK: Startup

    func start() async {
        await loadSavedLibrary()
        guard let client = try? makeClient(), client.isConnected else { return }
        connection = .connected(UserDefaults.standard.string(forKey: "businessName") ?? "Your business")
        await refresh()
    }

    private func makeClient() throws -> PrepSyncClient {
        let url = try PrepSyncClient.siteURL(from: siteAddress)
        return PrepSyncClient(baseURL: url, tokens: KeychainTokenStore(site: url))
    }

    // MARK: Connecting

    func connect() {
        errorMessage = nil
        let client: PrepSyncClient
        do { client = try makeClient() } catch { errorMessage = describe(error); return }
        UserDefaults.standard.set(client.baseURL.absoluteString, forKey: "siteAddress")
        siteAddress = client.baseURL.absoluteString
        pairingTask?.cancel()
        pairingTask = Task {
            do {
                let ticket = try await client.startPairing(deviceName: Host.current().localizedName ?? "Mac")
                connection = .pairing(ticket)
                openApprovalPage(ticket)
                let organization = try await client.waitForApproval(ticket)
                UserDefaults.standard.set(organization.name, forKey: "businessName")
                connection = .connected(organization.name)
                notice = "Connected to \(organization.name)."
                await refresh()
            } catch is CancellationError {
                connection = .notConnected
            } catch {
                connection = .notConnected
                errorMessage = describe(error)
            }
        }
    }

    func openApprovalPage(_ ticket: PairingTicket) {
        // Only open a page on the booking site the DJ typed in.
        guard let url = URL(string: ticket.verificationURL),
              let site = try? PrepSyncClient.siteURL(from: siteAddress),
              url.host == site.host, url.scheme == site.scheme else {
            errorMessage = "Open your booking site's admin and go to Connect a Mac. Your code is \(ticket.userCode)."
            return
        }
        NSWorkspace.shared.open(url)
    }

    func cancelPairing() {
        pairingTask?.cancel()
        pairingTask = nil
        connection = .notConnected
    }

    func disconnect() {
        try? makeClient().disconnect()
        connection = .notConnected
        events = []
        sheets = [:]
        selectedBookingID = nil
        notice = "This Mac is disconnected. Your crates and files were not changed."
    }

    // MARK: Gigs

    func refresh() async {
        guard isConnected, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let response = try await makeClient().fetchEvents(daysAhead: 90, includePastDays: 1)
            events = response.events
            lastRefreshed = Date()
            errorMessage = nil
            rebuildSheets()
            if selectedBookingID == nil || !events.contains(where: { $0.bookingId == selectedBookingID }) {
                selectedBookingID = events.first?.bookingId
            }
        } catch {
            if let syncError = error as? SyncError, case .disconnected = syncError {
                connection = .notConnected; events = []; sheets = [:]
            }
            // Keep showing the last list; never replace it with an empty one on error.
            errorMessage = describe(error)
        }
    }

    var selectedEvent: BookingEvent? { events.first { $0.bookingId == selectedBookingID } }

    func sheet(for bookingID: String) -> PrepSheet? { sheets[bookingID] }

    private func rebuildSheets() {
        djayExports.removeAll()
        var rebuilt: [String: PrepSheet] = [:]
        let byPath = Dictionary(library.tracks.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        for event in events {
            var sheet = PrepBuilder.build(event, library: library)
            for (entryID, path) in choices[event.bookingId] ?? [:] {
                if let track = byPath[path] { sheet.choose(track, for: entryID) }
            }
            rebuilt[event.bookingId] = sheet
        }
        sheets = rebuilt
    }

    func choose(_ track: LibraryTrack, entryID: String, bookingID: String) {
        djayExports[bookingID] = nil
        choices[bookingID, default: [:]][entryID] = track.path
        sheets[bookingID]?.choose(track, for: entryID)
    }

    // MARK: Library

    private var libraryCacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Booth Buddy", isDirectory: true).appendingPathComponent("library.json")
    }

    private func loadSavedLibrary() async {
        let url = libraryCacheURL
        let tracks: [LibraryTrack]? = await Task.detached {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode([LibraryTrack].self, from: data)
        }.value
        if let tracks, !tracks.isEmpty { setLibrary(tracks, save: false) }
    }

    private func setLibrary(_ tracks: [LibraryTrack], save: Bool) {
        library = LibraryIndex(tracks)
        let sources = Set(library.tracks.map(\.source))
        let names = sources.map { source -> String in
            switch source {
            case .serato: return "Serato"
            case .djayPro: return "djay Pro"
            case .rekordbox: return "rekordbox"
            case .folder: return "folders"
            case .appleMusic: return "Music"
            }
        }.sorted()
        librarySummary = "\(library.count.formatted()) songs from \(names.joined(separator: ", "))"
        rebuildSheets()
        if save {
            let url = libraryCacheURL
            let all = library.tracks
            Task.detached {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let data = try? JSONEncoder().encode(all) { try? data.write(to: url, options: .atomic) }
            }
        }
    }

    /// Serato libraries on this Mac and on connected drives.
    var seratoDatabases: [(path: String, volumeRoot: String)] {
        var found: [(path: String, volumeRoot: String)] = []
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/Music/_Serato_/database V2"
        if FileManager.default.fileExists(atPath: home) { found.append((path: home, volumeRoot: "/")) }
        for volume in (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? [] {
            let path = "/Volumes/\(volume)/_Serato_/database V2"
            if FileManager.default.fileExists(atPath: path) { found.append((path: path, volumeRoot: "/Volumes/\(volume)")) }
        }
        return found
    }

    func loadSerato() async {
        let databases = seratoDatabases
        guard !databases.isEmpty else {
            errorMessage = "No Serato library was found on this Mac or a connected drive. Open Serato once, or add a folder instead."
            return
        }
        await loadTracks(merge: true) {
            var all: [LibraryTrack] = []
            for db in databases { all += try SeratoDatabaseReader.read(fileAt: db.path, volumeRoot: db.volumeRoot) }
            return all
        }
    }

    func importRekordbox(_ url: URL) async {
        await loadTracks(merge: true) {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            return try RekordboxCollectionReader.read(Data(contentsOf: url))
        }
    }

    func scanFolder(_ url: URL) async {
        await loadTracks(merge: true) {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            return await FolderScanner(tagReader: AVTagReader()).scan(url.path)
        }
    }

    func loadDjay(folder: URL, playlist: URL? = nil) async {
        guard !isLoadingLibrary else { return }
        isLoadingLibrary = true
        djayVerification = nil
        defer { isLoadingLibrary = false }
        do {
            let (tracks, missing) = try await Task.detached(priority: .userInitiated) {
                let reader = DjayProLibraryReader(masterMusic: folder, tagReader: AVTagReader())
                if let playlist {
                    let report = try await reader.read(playlist)
                    return (report.matched, report.missing.count)
                }
                return (try await reader.scan(), 0)
            }.value
            masterMusic = folder
            UserDefaults.standard.set(folder, forKey: "masterMusic")
            djayVerification = (tracks.count, missing, playlist?.lastPathComponent ?? "Folder scan")
            let retained = library.tracks.filter { playlist != nil || $0.source != .djayPro }
            setLibrary(tracks + retained, save: true)
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func clearLibrary() {
        djayVerification = nil
        setLibrary([], save: true)
        librarySummary = "No library loaded yet"
    }

    private func loadTracks(merge: Bool, _ work: @escaping @Sendable () async throws -> [LibraryTrack]) async {
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        do {
            let tracks = try await Task.detached(priority: .userInitiated) { try await work() }.value
            let existing = merge ? library.tracks : []
            // Newer reads replace older entries for the same file.
            let fresh = Set(tracks.map(\.path))
            setLibrary(tracks + existing.filter { !fresh.contains($0.path) }, save: true)
            notice = "Library updated: \(librarySummary)."
            errorMessage = nil
        } catch {
            errorMessage = describe(error)
        }
    }

    // MARK: Exports

    private func exportDjay(_ sheet: PrepSheet, plan: ExportPlan) async {
        let bookingID = sheet.event.bookingId
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export for djay Pro"
        panel.message = "Choose a destination for both M3U8 and XML. Existing files will be preserved."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        djayExports[bookingID] = nil
        let root = masterMusic
        do {
            let report = try await Task.detached {
                try DjayProExporter.export(plan, masterMusic: root, to: folder)
            }.value
            errorMessage = nil
            notice = report.files.isEmpty ? "No selected tracks verified in \(root.path). No files saved."
                : "Saved djay Pro M3U8 and XML in \(folder.path)."
            guard sheets[bookingID] == sheet, root == masterMusic else { return }
            djayExports[bookingID] = report
            if !report.files.isEmpty && report.missingCount == 0 {
                await sendPrepStatus(bookingID, exportName: plan.name, targets: [.djayPro])
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func exportToSerato(_ bookingID: String) async {
        guard let sheet = sheets[bookingID] else { return }
        let plan = ExportPlan(sheet: sheet)
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/Music/_Serato_"
        do {
            let written = try await Task.detached { try SeratoCrateWriter.write(plan, event: sheet.event, homeSeratoFolder: home) }.value
            notice = "Wrote \(written.count) crates under Booth Buddy in Serato. Restart Serato if they don't show yet."
            errorMessage = nil
            await sendPrepStatus(bookingID, exportName: plan.name, targets: [.serato])
        } catch {
            errorMessage = describe(error)
        }
    }

    func saveFile(_ target: ExportTarget, bookingID: String) async {
        guard let sheet = sheets[bookingID] else { return }
        let plan = ExportPlan(sheet: sheet)
        let text: String, ext: String
        switch target {
        case .djayPro: await exportDjay(sheet, plan: plan); return
        case .m3u: text = M3UWriter.render(plan.all); ext = "m3u8"
        case .rekordbox: text = RekordboxXMLWriter.render(plan); ext = "xml"
        case .csv: text = CSVPrepSheetWriter.render(sheet); ext = "csv"
        case .serato: await exportToSerato(bookingID); return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(plan.name).\(ext)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            notice = target == .rekordbox
                ? "Saved. In rekordbox, open Preferences > Advanced > rekordbox xml, choose this file, then find it under rekordbox xml in the sidebar."
                : "Saved \(url.lastPathComponent)."
            errorMessage = nil
            if target != .csv { await sendPrepStatus(bookingID, exportName: plan.name, targets: [target]) }
        } catch {
            errorMessage = describe(error)
        }
    }

    /// Tells the booking site what is ready, only for confirmed or locked plans.
    func sendPrepStatus(_ bookingID: String, exportName: String?, targets: [ExportTarget]) async {
        guard let sheet = sheets[bookingID], sheet.event.canWriteCrates, isConnected else { return }
        do {
            try await makeClient().sendPrepStatus(PrepStatusReport(sheet: sheet, exportName: exportName, exportTargets: targets))
        } catch SyncError.planChanged {
            // The client changed the plan after the refresh this prep used: show the new plan and say so.
            await refresh()
            errorMessage = "Your files were saved, but the client changed the music plan after your last refresh. Booth Buddy refreshed it. Check what changed, then prep again."
        } catch {
            errorMessage = "Your files were saved, but the booking site didn't get the prep update. " + describe(error)
        }
    }

    func describe(_ error: Error) -> String {
        switch error {
        case let e as SyncError: return e.description
        case let e as PrepContractError: return e.description
        case let e as SeratoCrateWriter.WriteError: return e.description
        case let e as SeratoDatabaseReader.ReadError: return e.description
        case is RekordboxCollectionReader.ReadError:
            return "That file isn't a rekordbox collection. In rekordbox choose File > Export Collection in xml format."
        case let e as KeychainError: return e.description
        case is URLError:
            return "Booth Buddy couldn't reach the booking site. Check your internet connection and the site address."
        default: return error.localizedDescription
        }
    }
}
#endif
