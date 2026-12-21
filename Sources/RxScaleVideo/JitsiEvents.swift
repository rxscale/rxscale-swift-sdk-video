import Foundation

/// The lib-jitsi-meet errors that mean the video server refused the token: the connection's
/// authentication failed, the room needs an authenticated participant, or joining was not allowed.
private let tokenErrors: Set<String> = [
    "connection.passwordRequired",
    "conference.authenticationRequired",
    "conference.connectionError.notAllowed",
]

/// The lib-jitsi-meet errors of a broken connection.
private let networkErrors: Set<String> = [
    "connection.droppedError",
    "conference.connectionError",
]

/// The app's event for a call of Jitsi's view delegate, by the delegate method's name
/// (`conferenceJoined`, `conferenceTerminated`, `readyToClose`) and its data; `nil` for the calls
/// the app is not told about.
///
/// `conferenceTerminated` carries `error` only when the conference failed. A token the server
/// refuses while connecting ends the call without `error` (Jitsi connects before the conference
/// exists), so such a call is `.left`. `readyToClose` means that no conference runs any more: after
/// `conferenceTerminated` the screen drops it as a second end of the same call, and without one it
/// ends the call.
func videoEvent(name: String, data: [AnyHashable: Any]?) -> RxVideoEvent? {
    switch name {
    case "conferenceJoined":
        return .joined
    case "conferenceTerminated":
        guard
            let error = data?["error"] as? String,
            !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return .left
        }
        return .failed(videoFailure(error))
    case "readyToClose":
        return .left
    default:
        return nil
    }
}

private func videoFailure(_ error: String) -> RxVideoFailure {
    if tokenErrors.contains(error) {
        return .tokenExpired
    }
    if networkErrors.contains(error) {
        return .offline
    }
    return .sdk(error)
}
