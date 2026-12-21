/// The pre-join screen's accessibility identifiers, a stable contract for UI automation (XCUITest,
/// Maestro). The screen itself carries the identifier of its state (`preJoinStateIdentifier(_:)`).
/// They are spelled out rather than derived from the code's names, because automation depends on
/// them.
enum PreJoinIdentifier {
    static let logo = "rx_video_logo"
    static let title = "rx_video_title"
    static let status = "rx_video_status"
    static let message = "rx_video_message"
    static let join = "rx_video_join"
    static let openSettings = "rx_video_open_settings"
    static let tryAgain = "rx_video_try_again"
    static let retryConnection = "rx_video_retry_connection"
}

/// The identifier of the screen in `phase`. While iOS asks for the camera and the microphone, the
/// screen is the ready screen with "Join call" disabled, so it keeps the ready identifier.
func preJoinStateIdentifier(_ phase: PreJoinPhase) -> String {
    switch phase {
    case .ready, .askingForPermissions:
        return "rx_video_state_ready"
    case .inCall:
        return "rx_video_state_in_call"
    case .cameraDenied:
        return "rx_video_state_camera_denied"
    case .microphoneDenied:
        return "rx_video_state_microphone_denied"
    case .cameraAndMicrophoneDenied:
        return "rx_video_state_camera_and_microphone_denied"
    case .tokenExpired:
        return "rx_video_state_expired"
    case .offline:
        return "rx_video_state_offline"
    }
}

/// The identifier of `button`. "Try again" after a denied permission asks again, and "Try again"
/// when offline checks the connection, so the two have different identifiers.
func preJoinButtonIdentifier(_ button: PreJoinButton) -> String {
    switch button.action {
    case .join:
        return button.label == .tryAgain ? PreJoinIdentifier.tryAgain : PreJoinIdentifier.join
    case .openSettings:
        return PreJoinIdentifier.openSettings
    case .retryConnection:
        return PreJoinIdentifier.retryConnection
    }
}
