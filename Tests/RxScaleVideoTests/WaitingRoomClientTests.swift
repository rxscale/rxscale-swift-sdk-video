import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

/// The fixtures themselves: every one runs, and the rules every request follows.
final class WaitingRoomFixturesTests: XCTestCase {
    func testEveryFixtureRuns() async throws {
        let fixtures = try loadWaitingRoomFixtures()
        XCTAssertGreaterThanOrEqual(fixtures.count, 20, "the waiting-room fixtures are present")
        XCTAssertEqual(Set(fixtures.map { $0.kind }), ["client"], "every fixture is a client fixture")
        for fixture in fixtures {
            await runWaitingRoomFixture(fixture, file: #filePath, line: #line)
        }
    }

    /// A failing request's URL can end up in an error and in a crash report, so its query may only
    /// name what is not about the patient.
    func testNoRequestHasAQueryParameterThatCouldCarryPatientData() throws {
        var keys = Set<String>()
        for fixture in try loadWaitingRoomFixtures() {
            let expected = fixture.value["expected"]?["requests"]?.arrayValue ?? []
            let routes = Array(fixture.value["routes"]?.objectKeys ?? []) + expected.compactMap { $0["route"]?.stringValue }
            for route in routes {
                XCTAssertFalse(route.contains("?"), "\(fixture.name): a route is a path without a query: \(route)")
            }
            for request in expected {
                keys.formUnion(request["query"]?.objectKeys ?? [])
            }
        }
        XCTAssertEqual(keys.subtracting(["shop_uid"]), [], "query parameters outside the allowlist")
        XCTAssertTrue(keys.contains("shop_uid"), "the guard sees the one query the client sends")
    }

    func testEveryRouteWithAQueueUidCarriesItAsTheQueueCredentialAndNoOtherRouteDoes() throws {
        for fixture in try loadWaitingRoomFixtures() {
            for request in fixture.value["expected"]?["requests"]?.arrayValue ?? [] {
                let route = request["route"]?.stringValue ?? ""
                let headers = request["headers"]?.objectValue ?? [:]
                XCTAssertNotNil(headers["Authorization"], "\(fixture.name): \(route) checks Authorization")
                if route.contains("/queue-0001") {
                    XCTAssertEqual(headers["Authorization"], .string("Queue queue-0001"), "\(fixture.name): \(route)")
                } else {
                    XCTAssertEqual(headers["Authorization"], .null, "\(fixture.name): \(route) sends no credential")
                }
            }
        }
    }
}

final class WaitingRoomRegisterTests: XCTestCase {
    func testRegistersWithTheShopThePatientAndTheOptionalFields() async throws {
        try await runWaitingRoomFixtures("register-created", "register-without-optional-fields")
    }

    func testAShopWithoutSelfRegistrationIsNotFound() async throws {
        try await runWaitingRoomFixtures("register-not-allowed-for-shop")
    }

    func testRegisterIsNotRepeatedAfterA502() async throws {
        try await runWaitingRoomFixtures("register-not-retried")
    }
}

final class WaitingRoomStatusTests: XCTestCase {
    func testStatusCasesDecodeFromFixtures() async throws {
        try await runWaitingRoomFixtures(
            "status-waiting",
            "status-waiting-without-doctors",
            "status-allocated",
            "status-timed-out",
            "status-cancelled"
        )
    }

    func testAnUnknownStateIsAServerFailure() async throws {
        try await runWaitingRoomFixtures("status-unknown-state")
    }

    func testAnUnknownEntryIsNotFound() async throws {
        try await runWaitingRoomFixtures("status-not-found")
    }

    func testTheAPIsFixedBadRequestOnAStatusReadIsReadAgainAndTheEntryKeepsItsPlace() async throws {
        try await runWaitingRoomFixtures("status-api-failure-is-read-again")
    }

    func testAQueueUidThatCannotBeSentIsNotFoundWithoutARequest() async throws {
        try await runWaitingRoomFixtures("queue-uid-not-a-path-segment", "queue-uid-not-a-header-value")
    }

    func testOnlyTheFourStatesEndOrContinueTheQueue() {
        XCTAssertFalse(WaitingRoomStatus.waiting(position: 1, estimatedWaitMinutes: 0, doctorsOnline: 1).isFinal)
        XCTAssertTrue(WaitingRoomStatus.allocated.isFinal)
        XCTAssertTrue(WaitingRoomStatus.timedOut.isFinal)
        XCTAssertTrue(WaitingRoomStatus.cancelled.isFinal)
    }
}

final class WaitingRoomJoinTests: XCTestCase {
    func testTheJoinPayloadExpiresWithTheTokensExp() async throws {
        try await runWaitingRoomFixtures("join-payload")
    }

    func testAnEntryNoDoctorAcceptedHasNoJoinPayload() async throws {
        try await runWaitingRoomFixtures("join-payload-not-allocated")
    }

    func testATokenWithoutExpiryOrHostIsAServerFailure() async throws {
        try await runWaitingRoomFixtures("join-payload-token-without-expiry", "join-payload-token-without-host")
    }
}

final class WaitingRoomLeaveTests: XCTestCase {
    func testLeaveDeletesTheEntry() async throws {
        try await runWaitingRoomFixtures("leave")
    }
}

final class WaitingRoomPhoneTests: XCTestCase {
    func testPhoneReadsTheMaskedNumberOrNone() async throws {
        try await runWaitingRoomFixtures("phone-on-file", "phone-none")
    }

    func testSetPhoneSendsPut() async throws {
        let received = try await runWaitingRoomFixtures("set-phone")
        XCTAssertEqual(received["set-phone"]?.map { $0.route }, ["PUT /v1/patient/waiting-room/queue-0001/phone"])
    }

    func testANumberOnFileIsAConflict() async throws {
        try await runWaitingRoomFixtures("set-phone-already-on-file")
    }

    func testTheServersLengthRuleIsAValidationError() async throws {
        try await runWaitingRoomFixtures("set-phone-invalid")
    }
}

final class WaitingRoomOnlineDoctorsTests: XCTestCase {
    func testListsTheDoctorsOnline() async throws {
        try await runWaitingRoomFixtures("online-doctors", "online-doctors-none")
    }

    func testAnUnknownShopIsNotFound() async throws {
        try await runWaitingRoomFixtures("online-doctors-unknown-shop")
    }
}
