#if os(macOS)
import SwiftUI
import PrepCore

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.isConnected {
                MainView()
            } else {
                ConnectView()
            }
        }
        .background(CobaltTheme.canvas)
        .safeAreaInset(edge: .bottom) { MessageBar() }
    }
}

/// One line at the bottom for the latest result or problem.
struct MessageBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let error = model.errorMessage {
            bar(error, symbol: "exclamationmark.triangle.fill", tint: CobaltTheme.error) { model.errorMessage = nil }
        } else if let notice = model.notice {
            bar(notice, symbol: "checkmark.circle.fill", tint: CobaltTheme.ready) { model.notice = nil }
        }
    }

    private func bar(_ text: String, symbol: String, tint: Color, close: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", action: close).buttonStyle(.borderless)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(tint.opacity(0.1))
    }
}

struct ConnectView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 24) {
            Image(systemName: "music.note.list")
                .font(.system(size: 44)).foregroundStyle(CobaltTheme.info)
                .padding(16).background(CobaltTheme.tintSurface, in: Circle()).accessibilityHidden(true)
            Text("Booth Buddy").font(.largeTitle.weight(.semibold))
            Text("Your clients pick their music in your booking site. Booth Buddy finds those songs in your library and builds the crates for each gig.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 440)

            if case let .pairing(ticket) = model.connection {
                VStack(spacing: 14) {
                    Text("Approve this Mac in your booking site").font(.headline)
                    Text("Check that the code on the approval page matches:").foregroundStyle(.secondary)
                    Text(ticket.userCode)
                        .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                        .textSelection(.enabled)
                        .accessibilityLabel("Code \(ticket.userCode.map(String.init).joined(separator: " "))")
                    ProgressView().controlSize(.small)
                    HStack {
                        Button("Open Approval Page") { model.openApprovalPage(ticket) }.buttonStyle(CobaltPrimaryButtonStyle())
                        Button("Cancel") { model.cancelPairing() }.buttonStyle(CobaltSecondaryButtonStyle())
                    }
                }
                .padding(24).background(CobaltTheme.tintSurface, in: RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your booking site address").font(.headline)
                    TextField("book.yourbusiness.com", text: $model.siteAddress)
                        .textFieldStyle(.roundedBorder).frame(width: 360)
                        .onSubmit { model.connect() }
                }
                Button("Connect") { model.connect() }
                    .buttonStyle(CobaltPrimaryButtonStyle()).controlSize(.large)
                    .disabled(model.siteAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                Text("You'll approve this Mac while signed in to your booking site. Booth Buddy never asks for your password.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
            }
        }
        .modifier(CobaltCard(padding: 30))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var showingLibrary = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            GigList()
                .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            if let event = model.selectedEvent, let sheet = model.sheet(for: event.bookingId) {
                PrepView(sheet: sheet)
            } else if model.events.isEmpty && !model.isRefreshing {
                ContentUnavailableView("No upcoming gigs", systemImage: "calendar",
                                       description: Text("Confirmed bookings in the next 90 days show up here."))
            } else {
                ContentUnavailableView("Pick a gig", systemImage: "music.note.list")
            }
        }
        .toolbar {
            ToolbarItem {
                Button { showingLibrary = true } label: { Label("Library", systemImage: "books.vertical") }
                    .help(model.librarySummary)
            }
            ToolbarItem {
                Button { Task { await model.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(model.isRefreshing)
            }
        }
        .sheet(isPresented: $showingLibrary) { LibraryView().environment(model) }
        .onAppear { if model.library.count == 0 { showingLibrary = true } }
    }
}

struct GigList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedBookingID) {
            ForEach(model.events) { event in
                GigRow(event: event, sheet: model.sheet(for: event.bookingId)).tag(event.bookingId)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(CobaltTheme.card)
        .overlay { if model.isRefreshing && model.events.isEmpty { ProgressView() } }
        .navigationTitle("Gigs")
    }
}

struct GigRow: View {
    let event: BookingEvent
    let sheet: PrepSheet?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(event.displayTitle).font(.headline)
                Spacer()
                if let days = event.daysUntil() {
                    Text(days == 0 ? "Today" : days == 1 ? "Tomorrow" : days < 0 ? "Past" : "In \(days) days")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(Formatting.date(event.eventDate, start: event.startTime)).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                StatusChip(status: event.plannerStatus)
                if event.planChangedSinceLastPrep {
                    Label("Plan changed", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium)).foregroundStyle(CobaltTheme.warningText)
                        .accessibilityLabel("The client changed the plan since your last prep")
                }
            }
            if let r = sheet?.readiness, r.total > 0 {
                Text("\(r.found) of \(r.total) songs found").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
    }
}

struct StatusChip: View {
    let status: PlannerStatus?

    var body: some View {
        let ready = status?.allowsCrateWrites ?? false
        CobaltStatusBadge(title: status?.label ?? "No music plan yet",
                          symbol: ready ? "lock.fill" : "pencil",
                          color: ready ? CobaltTheme.ready : CobaltTheme.info)
    }
}

enum Formatting {
    /// "Sat, Mar 14, 2027 at 5:00 PM" from a local date and optional HH:mm, no time zone math.
    static func date(_ localDate: String, start: String?) -> String {
        guard let date = LocalDate(localDate) else { return localDate }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var parts = DateComponents(year: date.year, month: date.month, day: date.day)
        var withTime = false
        if let start, let colon = start.firstIndex(of: ":"),
           let h = Int(start[..<colon]), let m = Int(start[start.index(after: colon)...].prefix(2)) {
            parts.hour = h; parts.minute = m; withTime = true
        }
        guard let value = calendar.date(from: parts) else { return localDate }
        let formatter = DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = withTime ? "EEE, MMM d, yyyy 'at' h:mm a" : "EEE, MMM d, yyyy"
        return formatter.string(from: value)
    }
}
#endif
