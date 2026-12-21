/// What `RxVideoCallView` tells the app about the call.
public enum RxVideoEvent: Hashable, Sendable {
    /// The patient is in the call.
    case joined

    /// The call ended without an error: the patient hung up, the call was ended for them, or the
    /// app removed the view during the call.
    case left

    /// The call could not start, or it ended because of the failure.
    case failed(RxVideoFailure)
}

/// Why a call could not start or ended early.
public enum RxVideoFailure: Hashable, Sendable {
    /// The patient did not allow the camera. The screen links to the app's settings.
    case cameraDenied

    /// The patient did not allow the microphone. The screen links to the app's settings.
    case microphoneDenied

    /// The device has no internet connection, or the connection to the video server broke.
    case offline

    /// The join token has expired or the video server refused it. Get a new `JoinPayload`.
    case tokenExpired

    /// The video SDK reported another error; the text is its error name.
    case sdk(String)
}
