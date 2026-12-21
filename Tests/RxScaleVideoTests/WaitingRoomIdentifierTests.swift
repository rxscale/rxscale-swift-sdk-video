import Foundation
import XCTest
@testable import RxScaleVideo

/// The waiting-room screen's accessibility identifiers are a contract for UI automation, the same
/// names as the Android screen's test tags, so the tests spell each one out: the identifier of each
/// state, the elements each state shows, and the identifiers of the elements.
final class WaitingRoomIdentifierTests: XCTestCase {
    private let waitingPlace = WaitingPlace(position: 3, estimatedWaitMinutes: 30, doctorsOnline: 2)

    func testEachStateHasItsIdentifier() {
        let expected: [(WaitingPhase, String)] = [
            (.checking, "rx_waiting_state_checking"),
            (.waiting, "rx_waiting_state_waiting"),
            (.connecting, "rx_waiting_state_connecting"),
            (.connectFailed, "rx_waiting_state_connect_failed"),
            (.timedOut, "rx_waiting_state_timed_out"),
            (.cancelled, "rx_waiting_state_cancelled"),
            (.left, "rx_waiting_state_left"),
            (.unavailable, "rx_waiting_state_unavailable"),
        ]
        for (phase, identifier) in expected {
            XCTAssertEqual(WaitingRoomIdentifier.state(phase), identifier, "\(phase)")
        }
    }

    func testTheElementIdentifiers() {
        XCTAssertEqual(WaitingRoomIdentifier.logo, "rx_waiting_logo")
        XCTAssertEqual(WaitingRoomIdentifier.title, "rx_waiting_title")
        XCTAssertEqual(WaitingRoomIdentifier.status, "rx_waiting_status")
        XCTAssertEqual(WaitingRoomIdentifier.message, "rx_waiting_message")
        XCTAssertEqual(WaitingRoomIdentifier.position, "rx_waiting_position")
        XCTAssertEqual(WaitingRoomIdentifier.estimatedWait, "rx_waiting_estimated_wait")
        XCTAssertEqual(WaitingRoomIdentifier.doctorsOnline, "rx_waiting_doctors_online")
        XCTAssertEqual(WaitingRoomIdentifier.visitReason, "rx_waiting_visit_reason")
        XCTAssertEqual(WaitingRoomIdentifier.keepOpen, "rx_waiting_keep_open")
        XCTAssertEqual(WaitingRoomIdentifier.leaveWarning, "rx_waiting_leave_warning")
        XCTAssertEqual(WaitingRoomIdentifier.reconnecting, "rx_waiting_reconnecting")
        XCTAssertEqual(WaitingRoomIdentifier.phoneOnFile, "rx_waiting_phone_on_file")
        XCTAssertEqual(WaitingRoomIdentifier.phonePrompt, "rx_waiting_phone_prompt")
        XCTAssertEqual(WaitingRoomIdentifier.phoneInput, "rx_waiting_phone_input")
        XCTAssertEqual(WaitingRoomIdentifier.phoneSave, "rx_waiting_phone_save")
        XCTAssertEqual(WaitingRoomIdentifier.phoneError, "rx_waiting_phone_error")
        XCTAssertEqual(WaitingRoomIdentifier.leave, "rx_waiting_leave")
        XCTAssertEqual(WaitingRoomIdentifier.leaveFailed, "rx_waiting_leave_failed")
        XCTAssertEqual(WaitingRoomIdentifier.retry, "rx_waiting_retry")
        XCTAssertEqual(WaitingRoomIdentifier.rejoin, "rx_waiting_rejoin")
    }

    /// The README lists the identifiers apps automate with: every one the screen has, and no other.
    func testTheReadmeListsEveryIdentifierAndNoOther() throws {
        // Tests/RxScaleVideoTests/<this file> → the package's README.md, three folders up.
        let readmeURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("README.md")
        let readme = try String(contentsOf: readmeURL, encoding: .utf8)
        let section = try XCTUnwrap(
            readme.range(of: "For UI automation, the waiting-room screen's accessibility identifiers").map { readme[$0.lowerBound...] },
            "the README's paragraph on the waiting room's identifiers"
        )
        let paragraph = String(section.prefix { $0 != "#" })

        let elements = Set(matches(of: "`(rx_waiting_[a-z_]+)`", in: paragraph))
        let code: Set<String> = [
            WaitingRoomIdentifier.logo, WaitingRoomIdentifier.title, WaitingRoomIdentifier.status,
            WaitingRoomIdentifier.message, WaitingRoomIdentifier.position, WaitingRoomIdentifier.estimatedWait,
            WaitingRoomIdentifier.doctorsOnline, WaitingRoomIdentifier.visitReason, WaitingRoomIdentifier.keepOpen,
            WaitingRoomIdentifier.leaveWarning, WaitingRoomIdentifier.reconnecting, WaitingRoomIdentifier.phoneOnFile,
            WaitingRoomIdentifier.phonePrompt, WaitingRoomIdentifier.phoneInput, WaitingRoomIdentifier.phoneSave,
            WaitingRoomIdentifier.phoneError, WaitingRoomIdentifier.leave, WaitingRoomIdentifier.leaveFailed,
            WaitingRoomIdentifier.retry, WaitingRoomIdentifier.rejoin,
        ]
        XCTAssertEqual(code.count, 20)
        XCTAssertEqual(elements, code)

        let states = try XCTUnwrap(
            paragraph.range(of: "`rx_waiting_state_<state>` (").map { paragraph[$0.upperBound...].prefix { $0 != ")" } },
            "the list of states"
        )
        let shown = WaitingPhase.allCases.filter { $0 != .call }.map { $0.rawValue }
        XCTAssertEqual(matches(of: "`([a-z_]+)`", in: String(states)), shown)
    }

    /// The first capture group of every match of `pattern` in `text`, in order.
    private func matches(of pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            XCTFail("not a regular expression: \(pattern)")
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// The elements of each state, top to bottom, below the logo and the title.
    func testEachStateShowsItsElements() throws {
        let bundle = try languageBundle("en")
        func identifiers(_ state: WaitingRoomState, visitReason: String? = "Medication review", phone: PhoneSection = .hidden) -> [String] {
            waitingRoomContent(state: state, visitReason: visitReason, phone: phone, phoneInput: "", bundle: bundle).items.map { $0.id }
        }
        var waiting = WaitingRoomState()
        waiting.phase = .waiting
        waiting.place = waitingPlace
        let leave = ["rx_waiting_leave"]

        XCTAssertEqual(identifiers(WaitingRoomState()), ["rx_waiting_status", "rx_waiting_keep_open"] + leave)
        XCTAssertEqual(
            identifiers(waiting),
            ["rx_waiting_position", "rx_waiting_estimated_wait", "rx_waiting_doctors_online", "rx_waiting_visit_reason", "rx_waiting_keep_open"] + leave
        )
        XCTAssertEqual(
            identifiers(waiting, visitReason: nil, phone: .missing(saving: false, error: .failed)),
            [
                "rx_waiting_position", "rx_waiting_estimated_wait", "rx_waiting_doctors_online", "rx_waiting_keep_open",
                "rx_waiting_phone_prompt", "rx_waiting_phone_input", "rx_waiting_phone_error", "rx_waiting_phone_save",
            ] + leave
        )
        XCTAssertEqual(
            identifiers(waiting, phone: .onFile("***0100")),
            [
                "rx_waiting_position", "rx_waiting_estimated_wait", "rx_waiting_doctors_online", "rx_waiting_visit_reason",
                "rx_waiting_keep_open", "rx_waiting_phone_on_file",
            ] + leave
        )

        var away = waiting.backgrounded(at: .seconds(1)).readFailed().leaveStarted().leaveFailedNow()
        away.reconnecting = true
        XCTAssertEqual(
            identifiers(away, visitReason: nil),
            [
                "rx_waiting_position", "rx_waiting_estimated_wait", "rx_waiting_doctors_online", "rx_waiting_leave_warning",
                "rx_waiting_reconnecting", "rx_waiting_leave_failed",
            ] + leave
        )

        let connecting = waiting.received(.allocated)
        XCTAssertEqual(identifiers(connecting), ["rx_waiting_status", "rx_waiting_message"])
        XCTAssertEqual(identifiers(connecting.connectFailed(.network)), ["rx_waiting_status", "rx_waiting_message", "rx_waiting_retry"])
        XCTAssertEqual(identifiers(connecting.connected()), [], "the video call's own screen")
        for ended in [waiting.received(.timedOut), waiting.received(.cancelled), waiting.leaveSucceeded(), waiting.unavailable()] {
            XCTAssertEqual(identifiers(ended), ["rx_waiting_status", "rx_waiting_message", "rx_waiting_rejoin"], "\(ended.phase)")
        }
    }

    /// Leave is offered only while the patient is in the queue, disabled while the leave is under
    /// way; "Try again" and "Join the queue again" are the screen's main actions.
    func testTheButtonsOfEachState() throws {
        let bundle = try languageBundle("en")
        func button(_ state: WaitingRoomState, _ id: String) -> WaitingRoomItem.Kind? {
            waitingRoomContent(state: state, visitReason: nil, phone: .hidden, phoneInput: "", bundle: bundle).item(id)?.kind
        }
        var waiting = WaitingRoomState()
        waiting.phase = .waiting
        waiting.place = waitingPlace

        XCTAssertEqual(button(waiting, "rx_waiting_leave"), .button(label: "Leave the queue", action: .leave, prominent: false, enabled: true))
        XCTAssertEqual(
            button(waiting.leaveStarted(), "rx_waiting_leave"),
            .button(label: "Leave the queue", action: .leave, prominent: false, enabled: false)
        )
        XCTAssertEqual(
            button(waiting.received(.allocated).connectFailed(.other), "rx_waiting_retry"),
            .button(label: "Try again", action: .retry, prominent: true, enabled: true)
        )
        XCTAssertEqual(
            button(waiting.received(.cancelled), "rx_waiting_rejoin"),
            .button(label: "Join the queue again", action: .rejoin, prominent: true, enabled: true)
        )
    }
}
