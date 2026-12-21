import SwiftUI
@_spi(RxScaleInternal) import RxScaleCore
@_spi(RxScaleInternal) import RxScaleUI

/// The waiting room for `entry`, from `rxScale.waitingRoom.register(…)` or made from the queue uid
/// your backend registered, in your `RxTheme` colours, with your logo.
///
/// While the patient waits, the screen shows their place in the queue, the estimated wait, how many
/// doctors are online, the visit reason, a field for a phone number when none is on file, and
/// "Leave the queue". It reads the status every 15 seconds while the app is in the foreground
/// (`WaitingRoomClient.updates(_:)`), which keeps the patient visible to doctors, and stops when the
/// view leaves the screen.
///
/// - When the app goes to the background, the screen says that after about two minutes away
///   doctors no longer see the patient in the waiting room until they come back, and that the
///   patient keeps their place. Back after more than two minutes, it checks the status again
///   before it shows a position, and never shows the old one.
/// - When a doctor takes the patient, it reports `.allocated`, loads the call and hands over to the
///   video call's pre-join screen (`RxVideoCallView`), whose events arrive as `.video(_:)`.
/// - When the call cannot be loaded because the entry is not allocated any more, it goes back to
///   checking, and the next status read decides.
/// - When the call's link expires on the pre-join screen, it loads a new one.
/// - When the entry ends (`.timedOut`, `.cancelled`, `.left`, `.failed`), it offers "Join the queue
///   again", which reports `.rejoinRequested`: register again and show the new entry.
///
/// For UI automation, the screen has stable accessibility identifiers: `rx_waiting_state_<state>`
/// on the screen and `rx_waiting_<element>` on its elements, such as `rx_waiting_position` (see the
/// README). After the hand-over the video call's `rx_video_*` identifiers apply.
///
/// Your app's `Info.plist` needs `NSCameraUsageDescription` and `NSMicrophoneUsageDescription` for
/// the video call.
public struct RxWaitingRoomView: View {
    private let rx: RxScale
    private let entry: WaitingRoomEntry
    private let onEvent: (RxWaitingRoomEvent) -> Void

    /// - Parameters:
    ///   - rx: your `RxScale`; its theme styles the screen.
    ///   - entry: the patient's place in the queue.
    ///   - onEvent: receives the screen's events on the main thread.
    public init(rx: RxScale, entry: WaitingRoomEntry, onEvent: @escaping (RxWaitingRoomEvent) -> Void) {
        self.rx = rx
        self.entry = entry
        self.onEvent = onEvent
    }

    public var body: some View {
        WaitingRoomContainer(rx: rx, entry: entry, onEvent: onEvent)
            // A new entry is a new wait: it starts again from checking.
            .id(entry)
            // A container, so an identifier the app sets on this view names one element instead of
            // each element inside. The state's identifier sits on the content and stays in place.
            .accessibilityElement(children: .contain)
    }
}

/// `RxWaitingRoomView` for one entry: its state lives as long as the view. It shows the waiting
/// room, or the video call once a doctor took the patient.
@MainActor
struct WaitingRoomContainer: View {
    private let rx: RxScale
    private let onEvent: (RxWaitingRoomEvent) -> Void
    @StateObject private var model: WaitingRoomModel

    init(rx: RxScale, entry: WaitingRoomEntry, onEvent: @escaping (RxWaitingRoomEvent) -> Void) {
        self.rx = rx
        self.onEvent = onEvent
        _model = StateObject(wrappedValue: WaitingRoomModel(entry: entry, client: rx.waitingRoom, onEvent: onEvent))
    }

    var body: some View {
        // The app's latest closure receives the next events.
        let _ = model.setEventHandler(onEvent)
        ZStack {
            if let call = model.call {
                RxVideoCallView(rx: rx, payload: call) { event in
                    model.videoEvent(event)
                }
            } else {
                WaitingRoomScreen(
                    content: model.screen,
                    phoneInput: $model.phoneInput,
                    onAction: { action in model.perform(action) }
                )
                    .rxScaleTheme(rx)
            }
        }
        // On the container, which stays while the call replaces the waiting room.
        .onAppear {
            model.appeared()
        }
        .onDisappear {
            model.disappeared()
        }
    }
}
