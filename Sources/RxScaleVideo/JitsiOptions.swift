import Foundation
@_spi(RxScaleInternal) import RxScaleCore

/// The Jitsi features the call runs without, by their Jitsi feature flag names: Jitsi's own
/// pre-join page (the SDK shows its own), inviting and dial-in, video sharing, recording, live
/// streaming, chat, and the meeting password, security options and lobby controls.
let disabledFeatureFlags: [String] = [
    "prejoinpage.enabled",
    "invite.enabled",
    "invite-dial-in.enabled",
    "video-share.enabled",
    "recording.enabled",
    "ios.recording.enabled",
    "live-streaming.enabled",
    "chat.enabled",
    "meeting-password.enabled",
    "security-options.enabled",
    "lobby-mode.enabled",
]

/// What Jitsi starts the call with, as plain values; the adapter turns it into Jitsi's options as
/// is. Printing it leaves out the server, the room, the token and the subject.
struct ConferenceDescription: Equatable {
    var serverURL: URL
    var room: String
    var token: String
    var subject: String
    /// Jitsi config overrides set to a boolean.
    var configOverrides: [String: Bool]
    var featureFlags: [String: Bool]
}

/// The call for `payload`: its server, room and token, its title as the subject
/// (`fallbackSubject` when the room has none, so the room name is never shown), a name the patient
/// cannot change (it comes from the token), and `disabledFeatureFlags` off.
func conferenceDescription(_ payload: JoinPayload, fallbackSubject: String) -> ConferenceDescription {
    ConferenceDescription(
        serverURL: payload.serverURL,
        room: payload.roomName,
        token: payload.token,
        subject: payload.displayTitle ?? fallbackSubject,
        configOverrides: ["readOnlyName": true],
        featureFlags: Dictionary(uniqueKeysWithValues: disabledFeatureFlags.map { ($0, false) })
    )
}

extension ConferenceDescription: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "ConferenceDescription(serverURL: <redacted>, room: <redacted>, token: <redacted>, subject: <redacted>, "
            + "configOverrides: \(configOverrides), featureFlags: \(featureFlags))"
    }

    var debugDescription: String {
        description
    }

    var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "serverURL": "<redacted>",
                "room": "<redacted>",
                "token": "<redacted>",
                "subject": "<redacted>",
                "configOverrides": configOverrides,
                "featureFlags": featureFlags,
            ],
            displayStyle: .struct
        )
    }
}
