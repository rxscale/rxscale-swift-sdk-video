import SwiftUI
@_spi(RxScaleInternal) import RxScaleCore
@_spi(RxScaleInternal) import RxScaleUI

/// The video call for `payload`, from `rxScale.scheduling.join(…)`, starting with the SDK's
/// pre-join screen in your `RxTheme` colours, with your logo.
///
/// When the patient taps "Join call", the screen asks for the camera and the microphone and then
/// shows the call. It refuses to start, and reports `.failed`, when:
/// - the join token has less than 30 seconds left by its `exp` (`.tokenExpired`),
/// - the device is offline (`.offline`; checked when the screen appears and on "Join call"),
/// - the patient does not allow the camera or the microphone (`.cameraDenied`,
///   `.microphoneDenied`; the screen then links to the app's settings).
///
/// During the call `onEvent` receives `.joined`, then `.left` or `.failed`. A call the video server
/// ends straight away, for example because it refused the token while connecting, reports `.left`.
/// When a call ends, the screen shows the pre-join screen again, or the expired or offline state.
///
/// The call runs inside this view. When your app removes the view during the call (navigates away,
/// dismisses it), the SDK leaves the call and reports `.left`. In the background the call goes on
/// with audio. Each event reaches `onEvent` once.
///
/// For UI automation, the screen has stable accessibility identifiers: `rx_video_state_<state>` on
/// the screen and `rx_video_<element>` on its elements, such as `rx_video_join` (see the README).
///
/// Your app's `Info.plist` needs `NSCameraUsageDescription` and `NSMicrophoneUsageDescription`.
public struct RxVideoCallView: View {
    private let rx: RxScale
    private let payload: JoinPayload
    private let services: VideoCallServices
    private let onEvent: (RxVideoEvent) -> Void

    /// - Parameters:
    ///   - rx: your `RxScale`; its theme styles the pre-join screen.
    ///   - payload: the call to join.
    ///   - onEvent: receives the call's events on the main thread.
    public init(rx: RxScale, payload: JoinPayload, onEvent: @escaping (RxVideoEvent) -> Void) {
        self.init(rx: rx, payload: payload, services: .live, onEvent: onEvent)
    }

    /// The view on `services` instead of the device's.
    init(rx: RxScale, payload: JoinPayload, services: VideoCallServices, onEvent: @escaping (RxVideoEvent) -> Void) {
        self.rx = rx
        self.payload = payload
        self.services = services
        self.onEvent = onEvent
    }

    public var body: some View {
        VideoCallScreen(rx: rx, payload: payload, services: services, onEvent: onEvent)
            // A new payload is a new call: it starts again from the pre-join screen.
            .id(payload)
            .rxScaleTheme(rx)
            // A container, so an identifier the app sets on this view names one element (the
            // pre-join screen's scroll view) instead of each element inside. The state's identifier
            // sits on the content inside the scroll view and stays in place.
            .accessibilityElement(children: .contain)
    }
}

/// `RxVideoCallView` for one payload: its state lives as long as the view.
@MainActor
struct VideoCallScreen: View {
    private let onEvent: (RxVideoEvent) -> Void
    @StateObject private var model: VideoCallModel

    init(rx: RxScale, payload: JoinPayload, services: VideoCallServices, onEvent: @escaping (RxVideoEvent) -> Void) {
        self.onEvent = onEvent
        _model = StateObject(wrappedValue: VideoCallModel(
            payload: payload,
            fallbackTitle: localizedText(.defaultTitle),
            services: services,
            logger: rx.configuration.logger,
            onEvent: onEvent
        ))
    }

    var body: some View {
        // The app's latest closure receives the next events.
        let _ = model.setEventHandler(onEvent)
        ZStack {
            PreJoinScreen(
                title: model.title,
                content: preJoinContent(for: model.phase),
                stateIdentifier: preJoinStateIdentifier(model.phase),
                onAction: perform
            )
                // Under the call, VoiceOver reaches only the call.
                .accessibilityHidden(model.call != nil)
            if let call = model.call {
                callView(call)
            }
        }
        .task {
            await model.appeared()
        }
    }

    /// The call's view; a new one for each call, so a call never receives another call's events.
    private func callView(_ call: ActiveCall) -> some View {
        let handlers = model.handlers(forCall: call.id)
        return JitsiCallSurface(conference: call.conference, onEvent: handlers.onEvent, onRemoved: handlers.onRemoved)
            .id(call.id)
            .ignoresSafeArea()
            // The pre-join screen is hidden during the call, so the call carries the call's state.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(preJoinStateIdentifier(.inCall))
    }

    private func perform(_ action: PreJoinAction) {
        switch action {
        case .join:
            Task {
                await model.join()
            }
        case .openSettings:
            model.openSettings()
        case .retryConnection:
            Task {
                await model.retryConnection()
            }
        }
    }
}
