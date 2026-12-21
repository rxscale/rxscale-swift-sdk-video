import Foundation
@_spi(RxScaleInternal) import RxScaleCore

/// A join token with less than this left is refused before the call starts: connecting takes a
/// few seconds, and the device clock can be a little off. The same margin the SDK keeps for
/// booking tokens.
let tokenExpiryMargin: TimeInterval = 30

/// Whether the join `token` is refused at `now` because of its `exp`, read on the device (see
/// core's JWT reading). A token without a readable `exp` is left to the video server.
func isTokenExpired(_ token: String, now: Date) -> Bool {
    guard let expiresAt = jwtExpiresAt(token) else {
        return false
    }
    return expiresAt.timeIntervalSince(now) < tokenExpiryMargin
}

/// What the screen shows: the pre-join screen in one of its states, or the call.
enum PreJoinPhase: Hashable {
    case ready
    /// "Join call" was tapped: the checks run and iOS asks for the camera and the microphone.
    case askingForPermissions
    case inCall
    case cameraDenied
    case microphoneDenied
    case cameraAndMicrophoneDenied
    case tokenExpired
    case offline

    /// The failure reported on entering this state; `nil` for the states no refusal leads to.
    var failure: RxVideoFailure? {
        switch self {
        case .ready, .askingForPermissions, .inCall:
            return nil
        // One failure per refused start: both denied is reported as the camera.
        case .cameraDenied, .cameraAndMicrophoneDenied:
            return .cameraDenied
        case .microphoneDenied:
            return .microphoneDenied
        case .tokenExpired:
            return .tokenExpired
        case .offline:
            return .offline
        }
    }

    /// Whether "Join call", or "Try again" after a denied permission, may start a call from here.
    var canJoin: Bool {
        switch self {
        case .ready, .cameraDenied, .microphoneDenied, .cameraAndMicrophoneDenied:
            return true
        case .askingForPermissions, .inCall, .tokenExpired, .offline:
            return false
        }
    }
}

/// The denied state for the patient's answers; `nil` when both are allowed.
func permissionRefusal(camera: Bool, microphone: Bool) -> PreJoinPhase? {
    switch (camera, microphone) {
    case (false, false):
        return .cameraAndMicrophoneDenied
    case (false, true):
        return .cameraDenied
    case (true, false):
        return .microphoneDenied
    case (true, true):
        return nil
    }
}

/// Where the screen goes after `event`: back to the start, or to the failure's state.
func phaseAfter(_ event: RxVideoEvent) -> PreJoinPhase {
    switch event {
    case .joined:
        return .inCall
    case .left:
        return .ready
    case .failed(.tokenExpired):
        return .tokenExpired
    case .failed(.offline):
        return .offline
    case .failed:
        return .ready
    }
}

/// What a button of the pre-join screen does.
enum PreJoinAction: Hashable {
    /// Checks again, asks for what is missing and starts the call.
    case join
    case openSettings
    /// Checks the connection again.
    case retryConnection
}

struct PreJoinButton: Hashable {
    var label: VideoText
    var action: PreJoinAction
    /// Filled in the theme's primary colour; otherwise outlined.
    var prominent: Bool
    var enabled: Bool
}

/// What the pre-join screen shows under the title.
struct PreJoinContent: Hashable {
    /// What went wrong; `nil` while the patient can join or is in the call.
    var headline: VideoText?
    var headlineIsError: Bool
    var message: VideoText
    var buttons: [PreJoinButton]
}

func preJoinContent(for phase: PreJoinPhase) -> PreJoinContent {
    let join = PreJoinButton(label: .join, action: .join, prominent: true, enabled: true)
    switch phase {
    case .ready:
        return PreJoinContent(headline: nil, headlineIsError: false, message: .readyMessage, buttons: [join])
    case .askingForPermissions:
        var waiting = join
        waiting.enabled = false
        return PreJoinContent(headline: nil, headlineIsError: false, message: .readyMessage, buttons: [waiting])
    case .inCall:
        return PreJoinContent(headline: nil, headlineIsError: false, message: .inCall, buttons: [])
    case .cameraDenied, .microphoneDenied, .cameraAndMicrophoneDenied:
        let headline: VideoText
        switch phase {
        case .cameraDenied:
            headline = .cameraDenied
        case .microphoneDenied:
            headline = .microphoneDenied
        default:
            headline = .cameraAndMicrophoneDenied
        }
        return PreJoinContent(
            headline: headline,
            headlineIsError: true,
            message: .deniedMessage,
            buttons: [
                PreJoinButton(label: .openSettings, action: .openSettings, prominent: true, enabled: true),
                PreJoinButton(label: .tryAgain, action: .join, prominent: false, enabled: true),
            ]
        )
    case .tokenExpired:
        return PreJoinContent(headline: .expired, headlineIsError: true, message: .expiredMessage, buttons: [])
    case .offline:
        return PreJoinContent(
            headline: .offline,
            headlineIsError: true,
            message: .offlineMessage,
            buttons: [PreJoinButton(label: .tryAgain, action: .retryConnection, prominent: true, enabled: true)]
        )
    }
}

/// The line a screen reader announces when the screen enters `phase`: the headline when the state
/// has one (a refusal), else the message, as the status line of Android's polite live region.
/// `nil` while the checks run and iOS asks for the camera and the microphone: the screen says
/// nothing new then.
func preJoinStatusLine(_ phase: PreJoinPhase) -> VideoText? {
    if phase == .askingForPermissions {
        return nil
    }
    let content = preJoinContent(for: phase)
    return content.headline ?? content.message
}
