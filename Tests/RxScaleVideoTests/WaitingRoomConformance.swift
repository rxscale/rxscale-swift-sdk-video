import Foundation
import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

/// One waiting-room fixture: its name, its parsed value, and the object `JSONSerialization` read,
/// which keeps whole numbers whole when a response body is sent on.
struct WaitingRoomFixture {
    let name: String
    let value: JSONValue
    let raw: [String: Any]

    var kind: String {
        value["kind"]?.stringValue ?? ""
    }

    var scenario: String {
        value["scenario"]?.stringValue ?? ""
    }
}

enum WaitingRoomFixtureError: Error, CustomStringConvertible {
    case missingDirectory
    case notAnObject(String)
    case unknownKeys(String, String, Set<String>)
    case missingFixture(String)
    case unknownCall(String)

    var description: String {
        switch self {
        case .missingDirectory:
            return "no waiting-room conformance fixtures in the test resources"
        case .notAnObject(let name):
            return "\(name): not a JSON object"
        case .unknownKeys(let name, let place, let keys):
            return "\(name): unknown keys in \(place): \(keys.sorted())"
        case .missingFixture(let name):
            return "fixture \(name) is missing"
        case .unknownCall(let call):
            return "unknown call \(call)"
        }
    }
}

/// Thread-safe list for values recorded from `@Sendable` closures.
final class Recorded<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    func append(_ value: Value) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }

    var values: [Value] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private let clientKeys: Set<String> = ["scenario", "kind", "jwts", "steps", "routes", "expected"]
private let stepKeys: Set<String> = ["call", "args", "result"]
private let resultKeys: Set<String> = ["value", "error"]
private let responseKeys: Set<String> = ["status", "headers", "json", "text", "transport"]
private let expectedKeys: Set<String> = ["requests", "events"]
private let requestKeys: Set<String> = ["route", "bookingToken", "query", "headers", "json", "text"]
private let eventKeys: Set<String> = ["name", "level", "attributes"]
private let allowedEventAttributes: Set<String> = ["method", "status", "attempt", "error"]
private let bookingHeader = "X-RxScale-Booking-Token"

/// A class of this test target, whose bundle holds the target's resource bundle.
private final class FixtureLocator {}

/// The test target's copy of the fixtures, `conformance/waiting-room`, in its resource bundle.
///
/// The folder is found by looking, rather than through `Bundle.module`: the tests also see the
/// video module's own `Bundle.module` through `@testable import`, which would make the name
/// ambiguous.
func waitingRoomFixtureDirectory() -> URL? {
    let manager = FileManager.default
    var bases: [URL] = []
    for bundle in [Bundle(for: FixtureLocator.self), Bundle.main] {
        bases.append(contentsOf: [bundle.resourceURL, bundle.bundleURL].compactMap { $0 })
    }
    var candidates: [URL] = []
    for base in bases {
        candidates.append(base)
        let contents = (try? manager.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        for item in contents where item.pathExtension == "bundle" {
            // An iOS resource bundle is flat; a macOS one keeps its files in Contents/Resources.
            candidates.append(item)
            candidates.append(item.appendingPathComponent("Contents").appendingPathComponent("Resources"))
        }
    }
    for candidate in candidates {
        let directory = candidate.appendingPathComponent("conformance").appendingPathComponent("waiting-room")
        if manager.fileExists(atPath: directory.path) {
            return directory
        }
    }
    return nil
}

/// Every fixture of the waiting-room area, read from the copy in the test resources, sorted by file
/// name. Unknown keys fail the load, so a typo in a fixture cannot silently drop an expectation.
func loadWaitingRoomFixtures() throws -> [WaitingRoomFixture] {
    guard let directory = waitingRoomFixtureDirectory() else {
        throw WaitingRoomFixtureError.missingDirectory
    }
    let files = try FileManager.default
        .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    return try files.map { file -> WaitingRoomFixture in
        let name = file.deletingPathExtension().lastPathComponent
        let data = try Data(contentsOf: file)
        guard let object = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw WaitingRoomFixtureError.notAnObject(name)
        }
        let fixture = WaitingRoomFixture(name: name, value: JSONValue(foundation: object), raw: object)
        try checkKeys(fixture)
        return fixture
    }
}

private func checkKeys(_ fixture: WaitingRoomFixture) throws {
    func check(_ value: JSONValue?, _ allowed: Set<String>, _ place: String) throws {
        guard let value = value else {
            return
        }
        let unknown = value.objectKeys.subtracting(allowed)
        if !unknown.isEmpty {
            throw WaitingRoomFixtureError.unknownKeys(fixture.name, place, unknown)
        }
    }
    let value = fixture.value
    try check(value, clientKeys, "the fixture")
    for step in value["steps"]?.arrayValue ?? [] {
        try check(step, stepKeys, "a step")
        try check(step["result"], resultKeys, "a result")
    }
    let routes: [String: JSONValue] = value["routes"]?.objectValue ?? [:]
    for responses in routes.values {
        for response in responses.arrayValue ?? [] {
            try check(response, responseKeys, "a response")
        }
    }
    let expected = value["expected"]
    try check(expected, expectedKeys, "expected")
    for request in expected?["requests"]?.arrayValue ?? [] {
        try check(request, requestKeys, "a request")
    }
    for event in expected?["events"]?.arrayValue ?? [] {
        try check(event, eventKeys, "an event")
    }
}

/// Runs the fixtures `names` and returns the requests each one's server received.
@discardableResult
func runWaitingRoomFixtures(
    _ names: String...,
    file: StaticString = #filePath,
    line: UInt = #line
) async throws -> [String: [StubRequest]] {
    let all = try loadWaitingRoomFixtures()
    var received: [String: [StubRequest]] = [:]
    for name in names {
        guard let fixture = all.first(where: { $0.name == name }) else {
            throw WaitingRoomFixtureError.missingFixture(name)
        }
        received[name] = await runWaitingRoomFixture(fixture, file: file, line: line)
    }
    return received
}

func base64URLEncoded(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

/// A JWT with `claims` and a placeholder signature: the tests only need its claims.
func fixtureJWT(claims: [String: Any]) -> String {
    let header = base64URLEncoded(Data("{\"alg\":\"HS256\",\"typ\":\"JWT\"}".utf8))
    let payload = (try? JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys])) ?? Data()
    return "\(header).\(base64URLEncoded(payload)).c2lnbmF0dXJl"
}

private func substitute(_ value: JSONValue, _ jwts: [String: String]) -> JSONValue {
    switch value {
    case .string(let text):
        guard text.hasPrefix("$jwt:") else {
            return value
        }
        return .string(jwts[String(text.dropFirst(5))] ?? "no jwt named \(text)")
    case .array(let values):
        return .array(values.map { substitute($0, jwts) })
    case .object(let values):
        return .object(values.mapValues { substitute($0, jwts) })
    case .null, .bool, .number:
        return value
    }
}

private func substituteRaw(_ value: Any, _ jwts: [String: String]) -> Any {
    if let text = value as? String {
        guard text.hasPrefix("$jwt:") else {
            return text
        }
        return jwts[String(text.dropFirst(5))] ?? "no jwt named \(text)"
    }
    if let list = value as? [Any] {
        return list.map { substituteRaw($0, jwts) }
    }
    if let object = value as? [String: Any] {
        return object.mapValues { substituteRaw($0, jwts) }
    }
    return value
}

private func stubAnswer(_ response: [String: Any], jwts: [String: String]) -> StubAnswer {
    switch response["transport"] as? String {
    case "disconnect"?:
        return .failure(URLError(.networkConnectionLost))
    case "timeout"?:
        // What URLSession reports when the request's timeout fires.
        return .failure(URLError(.timedOut))
    case let other?:
        return .response(status: 598, headers: [:], body: Data("unknown transport \(other)".utf8))
    case nil:
        break
    }
    let status = (response["status"] as? NSNumber)?.intValue ?? 598
    var headers = response["headers"] as? [String: String] ?? [:]
    var body: Data?
    if let json = response["json"] {
        if !headers.keys.contains(where: { $0.caseInsensitiveCompare("Content-Type") == .orderedSame }) {
            headers["Content-Type"] = "application/json"
        }
        body = try? JSONSerialization.data(withJSONObject: substituteRaw(json, jwts), options: [.fragmentsAllowed])
    } else if let text = response["text"] as? String {
        body = Data(text.utf8)
    }
    return .response(status: status, headers: headers, body: body)
}

func entryFrom(_ json: JSONValue?) -> WaitingRoomEntry {
    WaitingRoomEntry(queueUid: json?["queueUid"]?.stringValue ?? "", visitReason: json?["visitReason"]?.stringValue)
}

private func jsonString(_ text: String?) -> JSONValue {
    guard let text = text else {
        return .null
    }
    return .string(text)
}

func fixtureJSON(_ entry: WaitingRoomEntry) -> JSONValue {
    .object(["queueUid": .string(entry.queueUid), "visitReason": jsonString(entry.visitReason)])
}

func fixtureJSON(_ status: WaitingRoomStatus) -> JSONValue {
    switch status {
    case let .waiting(position, estimatedWaitMinutes, doctorsOnline):
        return .object([
            "case": .string("waiting"),
            "position": .number(Double(position)),
            "estimatedWaitMinutes": .number(Double(estimatedWaitMinutes)),
            "doctorsOnline": .number(Double(doctorsOnline)),
        ])
    case .allocated:
        return .object(["case": .string("allocated")])
    case .timedOut:
        return .object(["case": .string("timedOut")])
    case .cancelled:
        return .object(["case": .string("cancelled")])
    }
}

func fixtureJSON(_ payload: JoinPayload) -> JSONValue {
    .object([
        "roomName": .string(payload.roomName),
        "token": .string(payload.token),
        "expiresAt": .number(payload.expiresAt.timeIntervalSince1970),
        "serverUrl": .string(payload.serverURL.absoluteString),
        "displayTitle": jsonString(payload.displayTitle),
    ])
}

func fixtureJSON(_ phone: WaitingRoomPhone) -> JSONValue {
    .object(["hasPhone": .bool(phone.hasPhone), "maskedNumber": jsonString(phone.maskedNumber)])
}

func fixtureJSON(_ doctor: OnlineDoctor) -> JSONValue {
    .object(["uid": .string(doctor.uid), "displayName": jsonString(doctor.displayName)])
}

/// An `RxError` in the fixtures' notation, e.g. `{"case": "server", "status": 502}`.
func fixtureJSON(_ error: RxError) -> JSONValue {
    var object: [String: JSONValue] = ["case": .string(errorCase(error))]
    switch error {
    case .network, .timeout, .notFound, .paymentRequired, .tokenProvider:
        break
    case .rateLimited(let retryAfter):
        object["retryAfter"] = retryAfter.map { JSONValue.number($0) } ?? .null
    case .validation(let fields, let messages):
        object["fields"] = JSONValue.object(fields.mapValues { list in JSONValue.array(list.map { JSONValue.string($0) }) })
        object["messages"] = .array(messages.map { JSONValue.string($0) })
    case .conflict(let message):
        object["message"] = .string(message)
    case .server(let status):
        object["status"] = .number(Double(status))
    case .unauthorized(let code):
        object["code"] = code.map { JSONValue.string($0) } ?? .null
    case .featureUnavailable(let feature):
        object["feature"] = .string(feature)
    }
    return .object(object)
}

private func perform(_ call: String, _ args: JSONValue, on client: WaitingRoomClient) async throws -> JSONValue {
    switch call {
    case "register":
        let entry = try await client.register(
            shopUid: args["shopUid"]?.stringValue ?? "",
            patientProfileUid: args["patientProfileUid"]?.stringValue ?? "",
            preferredDoctorUid: args["preferredDoctorUid"]?.stringValue,
            visitReason: args["visitReason"]?.stringValue
        )
        return fixtureJSON(entry)
    case "status":
        return fixtureJSON(try await client.status(entryFrom(args["entry"])))
    case "joinPayload":
        return fixtureJSON(try await client.joinPayload(entryFrom(args["entry"])))
    case "leave":
        try await client.leave(entryFrom(args["entry"]))
        return .null
    case "phone":
        return fixtureJSON(try await client.phone(entryFrom(args["entry"])))
    case "setPhone":
        try await client.setPhone(entryFrom(args["entry"]), phoneNumber: args["phoneNumber"]?.stringValue ?? "")
        return .null
    case "onlineDoctors":
        let doctors = try await client.onlineDoctors(shopUid: args["shopUid"]?.stringValue ?? "")
        return .array(doctors.map { fixtureJSON($0) })
    default:
        throw WaitingRoomFixtureError.unknownCall(call)
    }
}

/// The `updates` step: the stream's first status. A read that fails with an error that can pass is
/// not a result, and the next read follows after the interval. The polling counts on a clock of
/// the runner's, which the runner moves on while the polling waits and the fixture still has an
/// answer for the next read, so the reads come at once and stop with the fixture's answers.
private func firstUpdate(_ args: JSONValue, rx: RxScale, server: WaitingRoomServer, answers: Int) async throws -> JSONValue {
    let clock = ManualClock()
    let client = WaitingRoomClient(
        http: rx.http,
        joinPayloads: rx.joinPayloads,
        foreground: AppForeground(isForeground: true, clock: clock.clock)
    )
    let updates = client.updates(entryFrom(args["entry"]))
    let finished = Recorded<Bool>()
    let first = Task { () throws -> WaitingRoomStatus? in
        defer { finished.append(true) }
        var statuses = updates.makeAsyncIterator()
        return try await statuses.next()
    }
    let deadline = Date().addingTimeInterval(10)
    while finished.values.isEmpty && Date() < deadline {
        if clock.sleeping > 0 && server.requests.count < answers {
            clock.advance(by: WaitingRoomClient.pollInterval)
        }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }
    if finished.values.isEmpty {
        first.cancel()
    }
    guard let status = try await first.value else {
        return .null
    }
    return fixtureJSON(status)
}

/// Runs `fixture` through `rx.waitingRoom` of an `RxScale` on a stubbed session and checks every
/// expected value: each step's result, the requests per route with their credential, query,
/// headers and body, that no request carries a booking token, the SDK's events, and that no event
/// carries a path, a token or any string of the fixture.
@discardableResult
func runWaitingRoomFixture(_ fixture: WaitingRoomFixture, file: StaticString, line: UInt) async -> [StubRequest] {
    let context = "\(fixture.name): \(fixture.scenario)"
    let rawJwts = fixture.raw["jwts"] as? [String: Any] ?? [:]
    var jwts: [String: String] = [:]
    for (name, claims) in rawJwts {
        jwts[name] = fixtureJWT(claims: claims as? [String: Any] ?? [:])
    }
    let rawRoutes = fixture.raw["routes"] as? [String: Any] ?? [:]
    var routes: [String: [StubAnswer]] = [:]
    for (route, responses) in rawRoutes {
        let list = responses as? [Any] ?? []
        routes[route] = list.map { stubAnswer($0 as? [String: Any] ?? [:], jwts: jwts) }
    }
    let answers = routes.values.reduce(0) { $0 + $1.count }
    let server = WaitingRoomServer(routes: routes)
    server.start()
    defer { server.stop() }

    let events = Recorded<RxLogEvent>()
    let rx = stubbedRxScale(logger: RxLogger { event in events.append(event) })
    // The public entry point, as an app gets the client.
    let client = rx.waitingRoom

    let steps = fixture.value["steps"]?.arrayValue ?? []
    for (index, step) in steps.enumerated() {
        let call = step["call"]?.stringValue ?? ""
        let expected = substitute(step["result"] ?? .null, jwts)
        let actual: JSONValue
        do {
            let args = step["args"] ?? .object([:])
            let value: JSONValue
            if call == "updates" {
                value = try await firstUpdate(args, rx: rx, server: server, answers: answers)
            } else {
                value = try await perform(call, args, on: client)
            }
            actual = .object(["value": value])
        } catch let error as RxError {
            actual = .object(["error": fixtureJSON(error)])
        } catch {
            actual = .object(["unexpected": .string(String(describing: error))])
        }
        XCTAssertEqual(actual, expected, "\(context): step \(index) (\(call)) result", file: file, line: line)
    }

    let received = server.requests
    var actualByRoute: [String: [StubRequest]] = [:]
    for request in received {
        actualByRoute[request.route, default: []].append(request)
    }
    var expectedByRoute: [String: [JSONValue]] = [:]
    let expectedValue = fixture.value["expected"]
    for request in expectedValue?["requests"]?.arrayValue ?? [] {
        expectedByRoute[request["route"]?.stringValue ?? "", default: []].append(request)
    }
    XCTAssertEqual(
        actualByRoute.mapValues { $0.count },
        expectedByRoute.mapValues { $0.count },
        "\(context): requests per route",
        file: file,
        line: line
    )
    for (route, expectedList) in expectedByRoute {
        let actualList = actualByRoute[route] ?? []
        for (index, pair) in zip(expectedList, actualList).enumerated() {
            let (expected, actual) = pair
            let place = "\(context): \(route) #\(index)"
            XCTAssertEqual(expected["bookingToken"]?.boolValue, false, "\(place): the waiting room sends no booking token", file: file, line: line)
            XCTAssertNil(actual.header(bookingHeader), "\(place): booking token", file: file, line: line)

            var expectedQuery: [String: String] = [:]
            for (name, value) in expected["query"]?.objectValue ?? [:] {
                expectedQuery[name] = value.stringValue ?? ""
            }
            XCTAssertEqual(actual.query, expectedQuery, "\(place): query", file: file, line: line)

            for (header, value) in expected["headers"]?.objectValue ?? [:] {
                let sent = actual.header(header)
                if value.isNull {
                    XCTAssertNil(sent, "\(place): \(header) must not be sent", file: file, line: line)
                } else {
                    XCTAssertEqual(sent, value.stringValue, "\(place): \(header)", file: file, line: line)
                }
            }

            let body = actual.body ?? Data()
            if let json = expected["json"] {
                XCTAssertEqual(JSONValue(data: body), substitute(json, jwts), "\(place): body", file: file, line: line)
            }
            if let text = expected["text"]?.stringValue {
                XCTAssertEqual(String(decoding: body, as: UTF8.self), text, "\(place): body", file: file, line: line)
            }
        }
    }

    let sdkEvents = events.values.filter { !$0.name.hasPrefix("http_") }.map { event -> JSONValue in
        .object([
            "name": .string(event.name),
            "level": .string(event.level.rawValue),
            "attributes": .object(event.attributes.mapValues { JSONValue.string($0) }),
        ])
    }
    let expectedEvents = (expectedValue?["events"]?.arrayValue ?? []).map { event -> JSONValue in
        .object([
            "name": event["name"] ?? .null,
            "level": event["level"] ?? .null,
            "attributes": event["attributes"] ?? .object([:]),
        ])
    }
    XCTAssertEqual(sdkEvents, expectedEvents, "\(context): events", file: file, line: line)

    var sensitive = Set<String>()
    for step in steps {
        sensitive.formUnion(step["args"]?.strings ?? [])
    }
    sensitive.formUnion(JSONValue(foundation: rawJwts).strings)
    sensitive.formUnion(jwts.values)
    let routeValues: [String: JSONValue] = fixture.value["routes"]?.objectValue ?? [:]
    for responses in routeValues.values {
        for response in responses.arrayValue ?? [] {
            sensitive.formUnion(response["json"]?.strings ?? [])
        }
    }
    let secrets = sensitive.filter { $0.count >= 4 }
    for event in events.values {
        let unknown = Set(event.attributes.keys).subtracting(allowedEventAttributes)
        XCTAssertTrue(unknown.isEmpty, "\(context): \(event.name) has attributes \(unknown.sorted())", file: file, line: line)
        let text = event.attributes.values.joined(separator: " ")
        XCTAssertFalse(text.contains("/v1/"), "\(context): \(event.name) leaks a path: \(text)", file: file, line: line)
        for secret in secrets where text.contains(secret) || event.name.contains(secret) {
            XCTFail("\(context): \(event.name) leaks \(secret)", file: file, line: line)
        }
    }
    return received
}
