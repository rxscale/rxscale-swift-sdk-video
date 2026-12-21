import Foundation

/// The texts of the waiting-room screen, by their keys in the `WaitingRoom` strings table (English
/// and German).
enum WaitingText: String, CaseIterable, Hashable {
    case title
    case checking
    case positionLabel = "position_label"
    case estimatedWait = "estimated_wait"
    case next
    case doctorsOnline = "doctors_online"
    case noDoctorsOnline = "no_doctors_online"
    case visitReason = "visit_reason"
    case keepOpen = "keep_open"
    case leaveWarning = "leave_warning"
    case reconnecting
    case phoneOnFile = "phone_on_file"
    case phonePrompt = "phone_prompt"
    case phoneLabel = "phone_label"
    case phoneSave = "phone_save"
    case phoneInvalid = "phone_invalid"
    case phoneFailed = "phone_failed"
    case leave
    case leaveFailed = "leave_failed"
    case connecting
    case connectingMessage = "connecting_message"
    case connectFailed = "connect_failed"
    case connectFailedMessage = "connect_failed_message"
    case connectFailedOtherMessage = "connect_failed_other_message"
    case callExpired = "call_expired"
    case callExpiredMessage = "call_expired_message"
    case tryAgain = "try_again"
    case timedOut = "timed_out"
    case timedOutMessage = "timed_out_message"
    case cancelled
    case left
    case endedMessage = "ended_message"
    case unavailable
    case rejoin
}

/// The strings table of the waiting-room screen, next to the video screens' `Localizable`.
private let waitingRoomTable = "WaitingRoom"

/// `text` in the app's language, when the module has it, otherwise in English.
func waitingText(_ text: WaitingText, bundle: Bundle = videoBundle) -> String {
    bundle.localizedString(forKey: text.rawValue, value: nil, table: waitingRoomTable)
}

/// `text` with `number` in its place (`%ld`).
func waitingText(_ text: WaitingText, _ number: Int, bundle: Bundle = videoBundle) -> String {
    String(format: waitingText(text, bundle: bundle), number)
}

/// `text` with `value` in its place (`%@`).
func waitingText(_ text: WaitingText, _ value: String, bundle: Bundle = videoBundle) -> String {
    String(format: waitingText(text, bundle: bundle), value)
}
