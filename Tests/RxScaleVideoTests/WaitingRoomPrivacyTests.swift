import Foundation
import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

/// The queue uid is the patient's credential for their entry, and the visit reason and the phone
/// number are what the patient wrote: none of them may reach a log line, an error or a crash report.
final class WaitingRoomPrivacyTests: XCTestCase {
    private let queueUid = "queue-7c1e"

    func testPrintingAnEntryLeavesOutTheQueueUidAndTheVisitReason() {
        let entry = WaitingRoomEntry(queueUid: queueUid, visitReason: "Medication review")
        for text in [String(describing: entry), String(reflecting: entry), "\(entry)"] {
            XCTAssertFalse(text.contains(queueUid), text)
            XCTAssertFalse(text.contains("Medication review"), text)
        }
        XCTAssertEqual(String(describing: entry), "WaitingRoomEntry(queueUid: <redacted>, visitReason: <redacted>)")
        XCTAssertEqual(String(describing: WaitingRoomEntry(queueUid: queueUid)), "WaitingRoomEntry(queueUid: <redacted>, visitReason: nil)")
        let mirrored = Mirror(reflecting: entry).children.map { "\($0.label ?? ""): \($0.value)" }
        XCTAssertEqual(mirrored, ["queueUid: <redacted>", "visitReason: <redacted>"])
        XCTAssertEqual(WaitingRoomEntry(queueUid: queueUid), WaitingRoomEntry(queueUid: queueUid), "equality still compares the uid")
        XCTAssertNotEqual(WaitingRoomEntry(queueUid: queueUid), WaitingRoomEntry(queueUid: "queue-0002"))
    }

    func testPrintingThePhoneLeavesOutTheMaskedNumber() {
        let phone = WaitingRoomPhone(hasPhone: true, maskedNumber: "***0100")
        for text in [String(describing: phone), String(reflecting: phone)] {
            XCTAssertFalse(text.contains("0100"), text)
        }
        XCTAssertEqual(String(describing: phone), "WaitingRoomPhone(hasPhone: true, maskedNumber: <redacted>)")
        XCTAssertEqual(String(describing: WaitingRoomPhone(hasPhone: false, maskedNumber: nil)), "WaitingRoomPhone(hasPhone: false, maskedNumber: nil)")
        let mirrored = Mirror(reflecting: phone).children.map { "\($0.label ?? ""): \($0.value)" }
        XCTAssertEqual(mirrored, ["hasPhone: true", "maskedNumber: <redacted>"])
    }

    func testANetworkFailureNamesTheRouteButNeverTheQueueUidOrTheNumber() async throws {
        let server = WaitingRoomServer()
        server.start()
        defer { server.stop() }
        let entry = WaitingRoomEntry(queueUid: queueUid, visitReason: "Medication review")
        let client = stubbedWaitingRoom(stubbedRxScale())
        let calls: [(String, () async throws -> Void)] = [
            ("GET /v1/patient/waiting-room/{queue_uid}/status", { _ = try await client.status(entry) }),
            ("GET /v1/patient/waiting-room/{queue_uid}/video-token", { _ = try await client.joinPayload(entry) }),
            ("DELETE /v1/patient/waiting-room/{queue_uid}", { try await client.leave(entry) }),
            ("GET /v1/patient/waiting-room/{queue_uid}/phone", { _ = try await client.phone(entry) }),
            ("PUT /v1/patient/waiting-room/{queue_uid}/phone", { try await client.setPhone(entry, phoneNumber: "555-0100") }),
        ]
        for (route, call) in calls {
            // Every attempt breaks: the first and the HTTP stack's two retries.
            let path = route.split(separator: " ")[1].replacingOccurrences(of: "{queue_uid}", with: queueUid)
            let method = String(route.split(separator: " ")[0])
            for _ in 0..<3 {
                server.answer("\(method) \(path)", .failure(URLError(.networkConnectionLost)))
            }
            do {
                try await call()
                XCTFail("\(route): the call fails")
            } catch {
                guard case .network(let underlying)? = error as? RxError else {
                    XCTFail("\(route): a broken connection is network, not \(error)")
                    continue
                }
                XCTAssertEqual(error.localizedDescription, "The network request failed: \(route)")
                let everything = [
                    String(describing: error),
                    String(reflecting: error),
                    String(describing: underlying),
                    (underlying as NSError).userInfo.description,
                ].joined(separator: "\n")
                XCTAssertFalse(everything.contains(queueUid), "\(route): the queue uid stays out of the error")
                XCTAssertFalse(everything.contains("555-0100"), "\(route): the number stays out of the error")
            }
        }
        let sent = try XCTUnwrap(server.requests.first)
        XCTAssertTrue(sent.url.path.contains("/\(queueUid)/"), "the uid did go to the server, in the path")
        XCTAssertEqual(sent.header("Authorization"), "Queue \(queueUid)", "and as the credential")
    }
}
