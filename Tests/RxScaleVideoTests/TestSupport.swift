import Foundation
import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

/// The fake clock of every test.
let testNow = Date(timeIntervalSince1970: 1_894_698_000)

let testRoom = "room-0001"
let testTitle = "Example Health consultation"
let testPatient = "Jane Doe"
let testServer = "https://meet.example.com"
let testFallbackTitle = "Video consultation"

func base64URL(_ text: String) -> String {
    Data(text.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

/// The claims part of `joinToken`: the video host, the expiry, and the participant and room the way
/// join tokens carry them. `nil` leaves `exp` out.
func joinTokenClaims(exp: Date?) -> String {
    var claims = "{\"sub\":\"meet.example.com\""
    if let exp = exp {
        claims += ",\"exp\":\(Int64(exp.timeIntervalSince1970))"
    }
    claims += ",\"context\":{\"user\":{\"name\":\"\(testPatient)\"},\"room\":{\"display_title\":\"\(testTitle)\"}}}"
    return base64URL(claims)
}

/// An unsigned placeholder JWT that expires at `exp`.
func joinToken(exp: Date?) -> String {
    base64URL("{\"alg\":\"HS256\",\"typ\":\"JWT\"}") + "." + joinTokenClaims(exp: exp) + ".placeholder-signature"
}

func joinPayload(exp: Date? = testNow.addingTimeInterval(3600), displayTitle: String? = testTitle) -> JoinPayload {
    JoinPayload(
        roomName: testRoom,
        token: joinToken(exp: exp),
        expiresAt: exp ?? testNow.addingTimeInterval(3600),
        serverURL: URL(string: testServer)!,
        displayTitle: displayTitle
    )
}

/// What must never be logged or printed: the token and its claims, the participant, the title and
/// the room.
func patientData(in text: String, token: String) -> [String] {
    [token, joinTokenClaims(exp: testNow.addingTimeInterval(3600)), testPatient, testTitle, testRoom]
        .filter { text.contains($0) }
}

/// The events the screen reported, in order. Used on the main thread only.
final class EventList {
    var events: [RxVideoEvent] = []
}

/// Thread-safe list of the SDK's log events.
final class LogRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [RxLogEvent] = []

    var logger: RxLogger {
        RxLogger { [self] event in
            self.lock.lock()
            self.stored.append(event)
            self.lock.unlock()
        }
    }

    var events: [RxLogEvent] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// The device the screen runs on: clock, connection, camera and microphone access with the
/// patient's answers, the settings app and the video SDK's log.
@MainActor
final class FakeDevice {
    var now = testNow
    var online = true
    var access: [CallMedia: MediaAccess] = [.camera: .undetermined, .microphone: .undetermined]
    /// What the patient answers when asked.
    var answers: [CallMedia: Bool] = [.camera: true, .microphone: true]
    /// Keeps each permission dialog open until `answer(_:)`.
    var holdDialogs = false
    var logCanBeSilenced = true
    /// The screen whose phase `silencedDuring` records.
    weak var observed: VideoCallModel?

    private(set) var dialogs: [CallMedia] = []
    private(set) var onlineChecks = 0
    private(set) var settingsOpened = 0
    /// The screen's phase each time the video SDK's log was silenced.
    private(set) var silencedDuring: [PreJoinPhase?] = []
    private var openDialog: (media: CallMedia, continuation: CheckedContinuation<Bool, Never>)?

    var isDialogOpen: Bool {
        openDialog != nil
    }

    func grantAll() {
        access = [.camera: .granted, .microphone: .granted]
    }

    /// The patient answers the open permission dialog.
    func answer(_ granted: Bool) {
        guard let dialog = openDialog else {
            XCTFail("no permission dialog is open")
            return
        }
        openDialog = nil
        access[dialog.media] = granted ? .granted : .denied
        dialog.continuation.resume(returning: granted)
    }

    /// The services hold the device strongly: the screen owns its services, as it owns `.live`,
    /// and may outlive the test's own reference to the device. The device holds the screen only
    /// weakly (`observed`), so there is no cycle.
    var services: VideoCallServices {
        VideoCallServices(
            now: { self.now },
            isOnline: {
                self.onlineChecks += 1
                return self.online
            },
            requestAccess: { media in await self.request(media) },
            openSettings: { self.settingsOpened += 1 },
            silenceVideoSDKLog: {
                self.silencedDuring.append(self.observed?.phase)
                return self.logCanBeSilenced
            }
        )
    }

    private func request(_ media: CallMedia) async -> Bool {
        switch access[media] ?? .undetermined {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            dialogs.append(media)
            if holdDialogs {
                return await withCheckedContinuation { continuation in
                    self.openDialog = (media, continuation)
                }
            }
            let granted = answers[media] ?? true
            access[media] = granted ? .granted : .denied
            return granted
        }
    }
}

/// Lets the main actor run other work until `condition` holds; fails after a bound.
@MainActor
func waitUntil(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
    for _ in 0..<10_000 {
        if condition() {
            return
        }
        await Task.yield()
    }
    XCTFail("timed out waiting until \(what)", file: file, line: line)
}
