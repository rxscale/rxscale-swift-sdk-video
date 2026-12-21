@_spi(RxScaleInternal) import RxScaleCore

/// What `RxWaitingRoomView` tells the app. Each event reaches the app once.
public enum RxWaitingRoomEvent: Sendable {
    /// A doctor took the patient. The screen loads the video call and shows its pre-join screen.
    case allocated

    /// An event of the video call the screen handed over to.
    case video(RxVideoEvent)

    /// The server reports the entry as timed out. The screen offers to join again.
    case timedOut

    /// The entry was cancelled, not through this screen. The screen offers to join again.
    case cancelled

    /// The patient left the queue with the screen's "Leave the queue". The screen offers to join
    /// again.
    case left

    /// The entry cannot be read: the error says why, usually `RxError.notFound` for an unknown
    /// entry or a wrong queue uid. The screen offers to join again.
    case failed(RxError)

    /// The patient tapped "Join the queue again" after the entry ended. Register them again with
    /// `WaitingRoomClient.register(…)` and show the screen with the new entry.
    case rejoinRequested
}
