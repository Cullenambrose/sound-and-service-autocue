import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PrepCore

/// Errors are shown to the DJ in plain words. An error is never treated as "no songs".
public enum SyncError: Error, Equatable, CustomStringConvertible {
    case notConnected
    /// The connection key was revoked, or the DJ is no longer an owner of the business.
    case disconnected(String)
    case server(status: Int, code: String?, message: String)
    case badResponse(String)
    case pairingExpired
    case pairingDenied
    case invalidSiteAddress
    /// 2.1: the client changed the plan after the feed this prep used. Refresh and prep again.
    case planChanged

    public var description: String {
        switch self {
        case .notConnected: return "Connect Booth Buddy to your booking account first."
        case .disconnected(let message): return message.isEmpty ? "This Mac was disconnected from your booking account. Connect it again." : message
        case .server(_, _, let message): return message
        case .badResponse(let why): return why
        case .pairingExpired: return "The connection code expired. Start again to get a new code."
        case .pairingDenied: return "The connection was cancelled in your booking account."
        case .invalidSiteAddress: return "Enter your booking site's address, for example https://book.example.com."
        case .planChanged: return "The client changed the music plan after your last refresh. Booth Buddy refreshed it. Check what changed, then prep again."
        }
    }
}

public struct PairingTicket: Codable, Equatable, Sendable {
    public var deviceCode: String
    public var userCode: String
    public var verificationURL: String
    public var expiresIn: Int
    public var interval: Int

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code", userCode = "user_code", verificationURL = "verification_url"
        case expiresIn = "expires_in", interval
    }
}

public enum PairingPoll: Equatable, Sendable {
    case pending
    case slowDown
    case approved(organization: Organization)
}

/// Client for prep sync v2 (`contracts/prep-sync-v2.md`).
public struct PrepSyncClient: Sendable {
    public var baseURL: URL
    public var transport: HTTPTransport
    public var tokens: TokenStore

    public init(baseURL: URL, transport: HTTPTransport = URLSessionTransport(), tokens: TokenStore) {
        self.baseURL = baseURL; self.transport = transport; self.tokens = tokens
    }

    /// Accepts `book.example.com` or `https://book.example.com/admin` and keeps scheme + host (+ port).
    public static func siteURL(from text: String) throws -> URL {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.contains("://") { raw = "https://" + raw }
        guard var components = URLComponents(string: raw), let host = components.host, !host.isEmpty,
              components.scheme == "https" || (components.scheme == "http" && (host == "localhost" || host == "127.0.0.1"))
        else { throw SyncError.invalidSiteAddress }
        components.path = ""; components.query = nil; components.fragment = nil; components.user = nil; components.password = nil
        guard let url = components.url else { throw SyncError.invalidSiteAddress }
        return url
    }

    public var isConnected: Bool { ((try? tokens.load()) ?? nil) != nil }

    // MARK: Pairing

    public func startPairing(deviceName: String) async throws -> PairingTicket {
        let name = String(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        let body = try JSONSerialization.data(withJSONObject: ["device_name": name.isEmpty ? "Mac" : name])
        let (data, response) = try await call("POST", "/api/autocue/v2/pair/start", body: body, authorized: false)
        try ensureOK(data, response)
        try checkVersion(data)
        do { return try JSONDecoder().decode(PairingTicket.self, from: data) }
        catch { throw SyncError.badResponse("The booking site sent a connection code Booth Buddy couldn't read.") }
    }

    /// One poll. On approval the connection key is saved to the token store.
    public func pollPairing(_ ticket: PairingTicket) async throws -> PairingPoll {
        let body = try JSONSerialization.data(withJSONObject: ["device_code": ticket.deviceCode])
        let (data, response) = try await call("POST", "/api/autocue/v2/pair/poll", body: body, authorized: false)
        switch response.statusCode {
        case 202: return .pending
        case 429: return .slowDown
        case 410:
            let code = errorBody(data)?.code
            throw code == "denied" ? SyncError.pairingDenied : SyncError.pairingExpired
        case 200:
            struct Approved: Decodable { let status: String; let token: String; let organization: Organization }
            guard let approved = try? JSONDecoder().decode(Approved.self, from: data), approved.status == "approved",
                  approved.token.hasPrefix("ack_") else {
                throw SyncError.badResponse("The booking site's approval couldn't be read. Start again.")
            }
            try tokens.save(approved.token)
            return .approved(organization: approved.organization)
        default:
            try ensureOK(data, response)
            return .pending
        }
    }

    /// Polls every `interval` seconds until approved, denied or expired.
    public func waitForApproval(_ ticket: PairingTicket, sleep: @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }) async throws -> Organization {
        var interval = max(ticket.interval, 1)
        let deadline = Date().addingTimeInterval(TimeInterval(ticket.expiresIn))
        while Date() < deadline {
            try await sleep(UInt64(interval) * 1_000_000_000)
            switch try await pollPairing(ticket) {
            case .pending: continue
            case .slowDown: interval += 5
            case .approved(let organization): return organization
            }
        }
        throw SyncError.pairingExpired
    }

    public func disconnect() throws { try tokens.delete() }

    // MARK: Music plans

    public func fetchEvents(daysAhead: Int = 60, includePastDays: Int = 1) async throws -> EventsResponse {
        let days = min(max(daysAhead, 1), 120), past = min(max(includePastDays, 0), 14)
        let (data, response) = try await call("GET", "/api/autocue/v2/events?days_ahead=\(days)&include_past_days=\(past)")
        try ensureOK(data, response)
        do { return try EventsResponse.decode(data) }
        catch let error as PrepContractError { throw SyncError.badResponse(error.description) }
    }

    public func sendPrepStatus(_ report: PrepStatusReport) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let (data, response) = try await call("POST", "/api/autocue/v2/prep-status", body: try encoder.encode(report))
        try ensureOK(data, response)
    }

    // MARK: Plumbing

    func call(_ method: String, _ pathAndQuery: String, body: Data? = nil, authorized: Bool = true) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: pathAndQuery, relativeTo: baseURL)?.absoluteURL else { throw SyncError.invalidSiteAddress }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if authorized {
            guard let token = try tokens.load() else { throw SyncError.notConnected }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return try await transport.send(request)
    }

    struct ErrorBody: Decodable { let error: String?; let code: String? }

    func errorBody(_ data: Data) -> ErrorBody? { try? JSONDecoder().decode(ErrorBody.self, from: data) }

    func ensureOK(_ data: Data, _ response: HTTPURLResponse) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        let body = errorBody(data)
        let serverMessage = body?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch response.statusCode {
        case 401:
            try? tokens.delete()
            throw SyncError.disconnected("This Mac is no longer connected to your booking account. Connect it again.")
        case 403:
            try? tokens.delete()
            throw SyncError.disconnected("Your account is no longer an owner of this business, so Booth Buddy disconnected.")
        case 429:
            throw SyncError.server(status: 429, code: body?.code, message: "The booking site asked Booth Buddy to slow down. Try again in a minute.")
        case 409 where body?.code == "plan_changed":
            throw SyncError.planChanged
        case 503 where body?.code == "unavailable":
            let message = serverMessage?.isEmpty == false ? serverMessage! : "Booth Buddy connections aren't turned on for this booking site yet."
            throw SyncError.server(status: 503, code: body?.code, message: message)
        default:
            let message = (serverMessage?.isEmpty == false ? serverMessage! : "The booking site had a problem")
            throw SyncError.server(status: response.statusCode, code: body?.code, message: "\(message) (error \(response.statusCode)).")
        }
    }

    func checkVersion(_ data: Data) throws {
        struct Probe: Decodable { let contract_version: String? }
        if let version = (try? JSONDecoder().decode(Probe.self, from: data))?.contract_version {
            do { try PrepContract.checkVersion(version) }
            catch let error as PrepContractError { throw SyncError.badResponse(error.description) }
        }
    }
}
