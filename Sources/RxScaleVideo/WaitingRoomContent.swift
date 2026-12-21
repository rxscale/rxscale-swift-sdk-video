import Foundation
import SwiftUI

/// The waiting-room screen's accessibility identifiers, a stable contract for UI automation (XCUITest,
/// Maestro), the same names as the Android screen's test tags. The screen itself carries the
/// identifier of its state (`state(_:)`); after the hand-over the video call's own identifiers
/// (`rx_video_*`) apply. They are spelled out rather than derived from the code's names, because
/// automation depends on them.
enum WaitingRoomIdentifier {
    static let logo = "rx_waiting_logo"
    static let title = "rx_waiting_title"
    static let status = "rx_waiting_status"
    static let message = "rx_waiting_message"
    static let position = "rx_waiting_position"
    static let estimatedWait = "rx_waiting_estimated_wait"
    static let doctorsOnline = "rx_waiting_doctors_online"
    static let visitReason = "rx_waiting_visit_reason"
    static let keepOpen = "rx_waiting_keep_open"
    static let leaveWarning = "rx_waiting_leave_warning"
    static let reconnecting = "rx_waiting_reconnecting"
    static let phoneOnFile = "rx_waiting_phone_on_file"
    static let phonePrompt = "rx_waiting_phone_prompt"
    static let phoneInput = "rx_waiting_phone_input"
    static let phoneSave = "rx_waiting_phone_save"
    static let phoneError = "rx_waiting_phone_error"
    static let leave = "rx_waiting_leave"
    static let leaveFailed = "rx_waiting_leave_failed"
    static let retry = "rx_waiting_retry"
    static let rejoin = "rx_waiting_rejoin"

    /// The identifier of the screen in `phase`, `rx_waiting_state_<state>`.
    static func state(_ phase: WaitingPhase) -> String {
        "rx_waiting_state_" + phase.rawValue
    }
}

/// The phone section of the waiting screen.
enum PhoneSection: Equatable {
    /// Not loaded yet, or it could not be loaded: the screen shows nothing.
    case hidden
    case onFile(String)
    case missing(saving: Bool, error: PhoneError?)
}

enum PhoneError: Equatable {
    /// The server refused the number: 5 to 20 characters.
    case invalid
    case failed
}

/// What a button of the waiting-room screen does.
enum WaitingRoomAction: Hashable {
    case savePhone
    case leave
    /// Loads the video call again.
    case retry
    /// Asks the app to register the patient again.
    case rejoin
}

/// How a line of text looks.
enum WaitingLineStyle: Equatable {
    /// What happens, in the text colour.
    case status
    /// What went wrong, in the error colour.
    case failure
    /// A line in the text colour.
    case body
    /// A line in the secondary text colour.
    case secondary
    /// A warning line in the error colour.
    case warning
}

/// One element of the waiting-room screen, below the logo and the title.
struct WaitingRoomItem: Equatable, Identifiable {
    enum Kind: Equatable {
        case line(text: String, style: WaitingLineStyle)
        /// The place in the queue: the number, with its label for screen readers.
        case place(position: Int, label: String)
        case phoneField(label: String, enabled: Bool, invalid: Bool)
        case button(label: String, action: WaitingRoomAction, prominent: Bool, enabled: Bool)
    }

    /// The element's accessibility identifier.
    let id: String
    let kind: Kind
    /// The space above it.
    let spacingBefore: CGFloat

    /// What UI automation reads from it: a line's text, the place's number, a field's or a button's
    /// label.
    var text: String {
        switch kind {
        case .line(let text, _):
            return text
        case .place(let position, _):
            return String(position)
        case .phoneField(let label, _, _):
            return label
        case .button(let label, _, _, _):
            return label
        }
    }
}

/// What the waiting-room screen shows: its state's identifier, its title and its elements.
struct WaitingRoomContent: Equatable {
    var stateIdentifier: String
    var title: String
    var items: [WaitingRoomItem]

    func item(_ id: String) -> WaitingRoomItem? {
        items.first { $0.id == id }
    }
}

/// The screen for `state`, in the language of `bundle`.
func waitingRoomContent(
    state: WaitingRoomState,
    visitReason: String?,
    phone: PhoneSection,
    phoneInput: String,
    bundle: Bundle = videoBundle
) -> WaitingRoomContent {
    var items: [WaitingRoomItem] = []
    func line(_ id: String, _ text: String, _ style: WaitingLineStyle, spacing: CGFloat) {
        items.append(WaitingRoomItem(id: id, kind: .line(text: text, style: style), spacingBefore: spacing))
    }
    func text(_ key: WaitingText) -> String {
        waitingText(key, bundle: bundle)
    }
    func button(_ id: String, _ label: WaitingText, _ action: WaitingRoomAction, prominent: Bool, enabled: Bool, spacing: CGFloat) {
        let kind = WaitingRoomItem.Kind.button(label: text(label), action: action, prominent: prominent, enabled: enabled)
        items.append(WaitingRoomItem(id: id, kind: kind, spacingBefore: spacing))
    }
    // The keep-open hint, or the warning once the patient left the app, and a failed read.
    func notices() {
        if state.leftApp {
            line(WaitingRoomIdentifier.leaveWarning, text(.leaveWarning), .warning, spacing: 20)
        } else {
            line(WaitingRoomIdentifier.keepOpen, text(.keepOpen), .secondary, spacing: 20)
        }
        if state.reconnecting {
            line(WaitingRoomIdentifier.reconnecting, text(.reconnecting), .warning, spacing: 8)
        }
    }
    func leaveButton() {
        if state.leaveFailed {
            line(WaitingRoomIdentifier.leaveFailed, text(.leaveFailed), .warning, spacing: 32)
            button(WaitingRoomIdentifier.leave, .leave, .leave, prominent: false, enabled: !state.leaving, spacing: 8)
        } else {
            button(WaitingRoomIdentifier.leave, .leave, .leave, prominent: false, enabled: !state.leaving, spacing: 32)
        }
    }
    func phoneSection() {
        switch phone {
        case .hidden:
            break
        case .onFile(let masked):
            line(WaitingRoomIdentifier.phoneOnFile, waitingText(.phoneOnFile, masked, bundle: bundle), .secondary, spacing: 20)
        case .missing(let saving, let error):
            line(WaitingRoomIdentifier.phonePrompt, text(.phonePrompt), .body, spacing: 24)
            items.append(WaitingRoomItem(
                id: WaitingRoomIdentifier.phoneInput,
                kind: .phoneField(label: text(.phoneLabel), enabled: !saving, invalid: error != nil),
                spacingBefore: 8
            ))
            if let error = error {
                line(WaitingRoomIdentifier.phoneError, text(error == .invalid ? .phoneInvalid : .phoneFailed), .warning, spacing: 4)
            }
            let canSave = !phoneInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving
            button(WaitingRoomIdentifier.phoneSave, .phoneSave, .savePhone, prominent: false, enabled: canSave, spacing: 8)
        }
    }
    // A state without a place in the queue: what happened, and what it means.
    func ended(_ headline: WaitingText, _ message: WaitingText, failure: Bool) {
        line(WaitingRoomIdentifier.status, text(headline), failure ? .failure : .status, spacing: 0)
        line(WaitingRoomIdentifier.message, text(message), .secondary, spacing: 4)
    }
    func rejoin(_ headline: WaitingText, _ message: WaitingText) {
        ended(headline, message, failure: true)
        button(WaitingRoomIdentifier.rejoin, .rejoin, .rejoin, prominent: true, enabled: true, spacing: 32)
    }

    switch state.phase {
    case .checking:
        line(WaitingRoomIdentifier.status, text(.checking), .status, spacing: 0)
        notices()
        leaveButton()
    case .waiting:
        if let place = state.place {
            items.append(WaitingRoomItem(
                id: WaitingRoomIdentifier.position,
                kind: .place(position: place.position, label: text(.positionLabel)),
                spacingBefore: 0
            ))
            let wait = place.estimatedWaitMinutes > 0
                ? waitingText(.estimatedWait, place.estimatedWaitMinutes, bundle: bundle)
                : text(.next)
            line(WaitingRoomIdentifier.estimatedWait, wait, .secondary, spacing: 12)
            let doctors = place.doctorsOnline > 0
                ? waitingText(.doctorsOnline, place.doctorsOnline, bundle: bundle)
                : text(.noDoctorsOnline)
            line(WaitingRoomIdentifier.doctorsOnline, doctors, .secondary, spacing: 4)
            if let reason = visitReason {
                line(WaitingRoomIdentifier.visitReason, waitingText(.visitReason, reason, bundle: bundle), .secondary, spacing: 4)
            }
            notices()
            phoneSection()
            leaveButton()
        }
    case .connecting:
        ended(.connecting, .connectingMessage, failure: false)
    case .connectFailed:
        switch state.connectFailure {
        case .expired?:
            ended(.callExpired, .callExpiredMessage, failure: true)
        case .network?:
            ended(.connectFailed, .connectFailedMessage, failure: true)
        case .other?, nil:
            ended(.connectFailed, .connectFailedOtherMessage, failure: true)
        }
        button(WaitingRoomIdentifier.retry, .tryAgain, .retry, prominent: true, enabled: true, spacing: 32)
    case .timedOut:
        rejoin(.timedOut, .timedOutMessage)
    case .cancelled:
        rejoin(.cancelled, .endedMessage)
    case .left:
        rejoin(.left, .endedMessage)
    case .unavailable:
        rejoin(.unavailable, .endedMessage)
    case .call:
        // The video call's own screen; never shown here.
        break
    }
    return WaitingRoomContent(
        stateIdentifier: WaitingRoomIdentifier.state(state.phase),
        title: text(.title),
        items: items
    )
}

/// What the screen announces to a screen reader.
enum WaitingAnnouncement: Equatable {
    case place(Int)
    case text(WaitingText)
}

/// What a screen reader announces when the screen goes from `before` to `after`, as Android's
/// polite live regions do: the place in the queue, the status line, a connection problem, and the
/// leave warning when the patient comes back to the app. `nil` for nothing.
func waitingAnnouncement(from before: WaitingRoomState, to after: WaitingRoomState) -> WaitingAnnouncement? {
    if after.phase != before.phase {
        return phaseAnnouncement(after)
    }
    if after.phase == .waiting, let place = after.place, place.position != before.place?.position {
        return .place(place.position)
    }
    if after.reconnecting && !before.reconnecting {
        return .text(.reconnecting)
    }
    if before.awaySince != nil && after.awaySince == nil && after.leftApp && after.phase.polls {
        return .text(.leaveWarning)
    }
    return nil
}

/// The announcement on entering the state: its place or its status line.
private func phaseAnnouncement(_ state: WaitingRoomState) -> WaitingAnnouncement? {
    switch state.phase {
    case .checking:
        return .text(.checking)
    case .waiting:
        return state.place.map { .place($0.position) }
    case .connecting:
        return .text(.connecting)
    case .connectFailed:
        return .text(state.connectFailure == .expired ? .callExpired : .connectFailed)
    case .timedOut:
        return .text(.timedOut)
    case .cancelled:
        return .text(.cancelled)
    case .left:
        return .text(.left)
    case .unavailable:
        return .text(.unavailable)
    case .call:
        return nil
    }
}

/// The words of `announcement` in the language of `bundle`; the place reads as on the screen,
/// "3, Your place in the queue".
func announcementText(_ announcement: WaitingAnnouncement, bundle: Bundle = videoBundle) -> String {
    switch announcement {
    case .place(let position):
        return "\(position), " + waitingText(.positionLabel, bundle: bundle)
    case .text(let text):
        return waitingText(text, bundle: bundle)
    }
}
