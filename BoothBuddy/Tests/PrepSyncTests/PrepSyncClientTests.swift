import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import PrepSync
@testable import PrepCore

final class MockTransport: HTTPTransport, @unchecked Sendable {
    var responses: [(Int, String)] = []
    var requests: [URLRequest] = []
    private let lock = NSLock()

    private func next(_ request: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        return responses.isEmpty ? (500, "{}") : responses.removeFirst()
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = next(request)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

final class PrepSyncClientTests: XCTestCase {
    let base = URL(string: "https://book.example.com")!

    func fixture() throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "events-response", withExtension: "json", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testSiteAddressParsing() throws {
        XCTAssertEqual(try PrepSyncClient.siteURL(from: " book.example.com/admin?x=1 ").absoluteString, "https://book.example.com")
        XCTAssertEqual(try PrepSyncClient.siteURL(from: "http://localhost:3000").absoluteString, "http://localhost:3000")
        XCTAssertThrowsError(try PrepSyncClient.siteURL(from: "http://book.example.com"))
        XCTAssertThrowsError(try PrepSyncClient.siteURL(from: ""))
    }

    func testPairingFlowSavesTheKey() async throws {
        let transport = MockTransport()
        transport.responses = [
            (200, #"{"contract_version":"2.0.0","device_code":"dc","user_code":"BCDF-GHJK","verification_url":"https://book.example.com/admin/connect-mac?code=BCDF-GHJK","expires_in":600,"interval":5}"#),
            (202, #"{"status":"pending"}"#),
            (429, #"{"error":"slow down","code":"slow_down"}"#),
            (200, #"{"status":"approved","token":"ack_secret","organization":{"id":"o1","name":"Example DJ Co"}}"#),
        ]
        let tokens = InMemoryTokenStore()
        let client = PrepSyncClient(baseURL: base, transport: transport, tokens: tokens)
        let ticket = try await client.startPairing(deviceName: "Studio Mac")
        XCTAssertEqual(ticket.userCode, "BCDF-GHJK")
        XCTAssertNil(transport.requests[0].value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(transport.requests[0].httpBody)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: body) as? [String: String])?["device_name"], "Studio Mac")

        let sleeps = SleepRecorder()
        let org = try await client.waitForApproval(ticket, sleep: { await sleeps.record($0) })
        XCTAssertEqual(org.name, "Example DJ Co")
        XCTAssertEqual(try tokens.load(), "ack_secret")
        let recorded = await sleeps.values
        XCTAssertEqual(recorded, [5, 5, 10].map { UInt64($0) * 1_000_000_000 })
    }

    func testPairingDeniedAndExpired() async throws {
        let transport = MockTransport()
        transport.responses = [(410, #"{"error":"Cancelled","code":"denied"}"#), (410, #"{"error":"Expired","code":"expired"}"#)]
        let client = PrepSyncClient(baseURL: base, transport: transport, tokens: InMemoryTokenStore())
        let ticket = PairingTicket(deviceCode: "d", userCode: "u", verificationURL: "", expiresIn: 600, interval: 5)
        do { _ = try await client.pollPairing(ticket); XCTFail() } catch { XCTAssertEqual(error as? SyncError, .pairingDenied) }
        do { _ = try await client.pollPairing(ticket); XCTFail() } catch { XCTAssertEqual(error as? SyncError, .pairingExpired) }
    }

    func testFetchEventsSendsKeyAndDecodes() async throws {
        let transport = MockTransport()
        transport.responses = [(200, try fixture())]
        let client = PrepSyncClient(baseURL: base, transport: transport, tokens: InMemoryTokenStore("ack_k"))
        let response = try await client.fetchEvents(daysAhead: 500)
        XCTAssertEqual(response.events.count, 2)
        let request = transport.requests[0]
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ack_k")
        XCTAssertEqual(request.url?.absoluteString, "https://book.example.com/api/autocue/v2/events?days_ahead=120&include_past_days=1")
    }

    func testErrorsAreNeverEmptyLists() async throws {
        let transport = MockTransport()
        transport.responses = [
            (500, #"{"error":"Database not configured","code":"unavailable"}"#),
            (200, try fixture().replacingOccurrences(of: "\"2.1.0\"", with: "\"1.0.0\"")),
            (401, #"{"error":"Invalid token","code":"unauthorized"}"#),
        ]
        let tokens = InMemoryTokenStore("ack_k")
        let client = PrepSyncClient(baseURL: base, transport: transport, tokens: tokens)
        do { _ = try await client.fetchEvents(); XCTFail() } catch {
            guard case let .server(status, _, message)? = error as? SyncError else { return XCTFail("\(error)") }
            XCTAssertEqual(status, 500)
            XCTAssertTrue(message.contains("Database not configured"))
        }
        do { _ = try await client.fetchEvents(); XCTFail() } catch {
            guard case .badResponse? = error as? SyncError else { return XCTFail("\(error)") }
        }
        do { _ = try await client.fetchEvents(); XCTFail() } catch {
            guard case .disconnected? = error as? SyncError else { return XCTFail("\(error)") }
        }
        XCTAssertNil(try tokens.load(), "a revoked key is forgotten")
        do { _ = try await client.fetchEvents(); XCTFail() } catch { XCTAssertEqual(error as? SyncError, .notConnected) }
    }

    func testSendPrepStatus() async throws {
        let transport = MockTransport()
        transport.responses = [(200, #"{"ok":true,"status":{}}"#)]
        let client = PrepSyncClient(baseURL: base, transport: transport, tokens: InMemoryTokenStore("ack_k"))
        let event = try EventsResponse.decode(Data(try fixture().utf8)).events[0]
        let sheet = PrepBuilder.build(event, library: LibraryIndex([]))
        try await client.sendPrepStatus(PrepStatusReport(sheet: sheet, exportName: nil, exportTargets: []))
        let request = transport.requests[0]
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/autocue/v2/prep-status")
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["booking_id"] as? String, event.bookingId)
        XCTAssertEqual(body["matched_count"] as? Int, 0)
        XCTAssertEqual(body["plan_fingerprint"] as? String, event.planFingerprint)
    }

    func testStalePrepIsRefusedAsPlanChangedAndTheKeyIsKept() async throws {
        let transport = MockTransport()
        transport.responses = [
            (409, #"{"error":"The client changed the plan since this refresh.","code":"plan_changed"}"#),
            (503, #"{"error":"A client’s music plan couldn’t be read. Try again in a minute.","code":"unavailable"}"#),
        ]
        let tokens = InMemoryTokenStore("ack_k")
        let client = PrepSyncClient(baseURL: base, transport: transport, tokens: tokens)
        let event = try EventsResponse.decode(Data(try fixture().utf8)).events[0]
        let report = PrepStatusReport(sheet: PrepBuilder.build(event, library: LibraryIndex([])), exportName: nil, exportTargets: [])
        do { try await client.sendPrepStatus(report); XCTFail() } catch { XCTAssertEqual(error as? SyncError, .planChanged) }
        XCTAssertEqual(try tokens.load(), "ack_k", "a changed plan never disconnects the Mac")
        do { try await client.sendPrepStatus(report); XCTFail() } catch {
            guard case let .server(status, _, message)? = error as? SyncError else { return XCTFail("\(error)") }
            XCTAssertEqual(status, 503)
            XCTAssertTrue(message.contains("music plan couldn’t be read"))
        }
    }
}

actor SleepRecorder {
    var values: [UInt64] = []
    func record(_ v: UInt64) { values.append(v) }
}
